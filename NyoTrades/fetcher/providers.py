"""The AI providers the companion's own AI runs talk to (ai.py), over HTTPS and JSON with Python's
standard library alone: Anthropic's Messages API, OpenAI's Responses API, Google's Gemini API, and
any server that speaks OpenAI's Chat Completions ("own address": OpenRouter, a local model).

Every adapter has the same shape:
    conversation = adapter.begin(system, tools, opening)      tools: [(name, description, schema)]
    turn = adapter.send(conversation, most_out)                 a Turn: text, calls, stop, used
    adapter.give(conversation, turn, results, note)             results: [(call id, text, failed)];
                                                                note: a line of the program's after them
    adapter.say(conversation, text)                             one more line of the program's (after
                                                                an empty turn: in the last user message)
    adapter.models()                                            the provider's model IDs
    found = adapter.search(system, query, most_out, searches)  Anthropic and OpenAI only (SEARCHERS): one
                                                                search with the provider's web search
                                                                alone, a Found (its text and the sources
                                                                it reported); no tool of ours
The conversation only grows: what a provider sent is appended as it came (its thinking, its thought
signatures), never rebuilt.

What a provider sends is never shown or written anywhere: a failure is a ProviderError with one of
OUTCOMES only (by the HTTP status and the error's type or code, never by its words; one exception, said
at Anthropic.classify: a 400 whose message names the credit balance is no_credit). Only the model's
own text leaves this module, and ai.py passes that through companion.plain_text before anyone sees it.
The key goes only to the provider's own host (own address: to the address the player typed), in a
header, never in an address; no redirect is followed, no proxy of the environment is used.
"""

import collections
import http.client
import ipaddress
import json
import re
import socket
import ssl
import threading
import urllib.parse

# what can come of a request, besides an answer
OUTCOMES = ("wrong_key", "not_allowed", "no_credit", "rate_limit", "limit", "busy", "model_unknown", "bad_request",
            "no_connection", "unexpected", "stopped", "search_refused")
# the providers' own addresses (the tests give their own stub's)
BASES = {
    "anthropic": "https://api.anthropic.com",
    "openai": "https://api.openai.com/v1",
    "gemini": "https://generativelanguage.googleapis.com/v1beta",
}
ANTHROPIC_VERSION = "2026-10-21"
# seconds a request may go without a byte (streamed: between two lines; the stream pings meanwhile),
# and seconds a connection may take to be made
QUIET_MOST, STREAM_QUIET_MOST, CONNECT_MOST = 300, 120, 15
# bytes an answer may have at most (a stream: all its lines)
ANSWER_MOST = 8_000_000
# tries after a busy provider or a rate limit, and the longest wait between two (retry-after, bounded)
RETRIES, RETRY_WAIT_MOST = 2, 60
# a model's ID as the page may show it (OpenRouter's have a slash and a colon); so many kept at most
MODEL_ID = re.compile(r"[A-Za-z0-9][A-Za-z0-9._:/@+-]{0,99}")
MODELS_MOST = 300
# what the connection test may write at most (a model that thinks first may be cut short: that counts as working)
TEST_OUT = 256
# pages of a model list read at most
PAGES_MOST = 5

Turn = collections.namedtuple("Turn", "text calls stop used")
# What a search (search(): the provider's web search alone, Anthropic and OpenAI) brought: its final
# text, the addresses the provider reported (SOURCES_MOST at most), the searches it ran, the codes of
# those that failed, how many brought results, how it ended (done, cut_off, declined), what it used
Found = collections.namedtuple("Found", "text sources searches failures results stop used earlier", defaults=((),))
# earlier: the runs of text before the final one (each the text between two blocks that are not text;
# OpenAI: the earlier message items'), oldest first, the last EARLIER_MOST, each cut at RUN_MOST characters:
# a list written before one more search is not lost
EARLIER_MOST, RUN_MOST = 8, 60_000


def _runs(segments):
    """the runs of text worth keeping: not blank, each cut at RUN_MOST, the last EARLIER_MOST"""
    return tuple(segment[:RUN_MOST] for segment in segments if segment.strip())[-EARLIER_MOST:]
SOURCES_MOST, SOURCE_LONGEST = 200, 2000


def bounded_sources(urls):
    """the addresses a search reported: each cut at SOURCE_LONGEST characters first, the same once, in
    their order, SOURCES_MOST at most"""
    seen, kept = set(), []
    for url in urls:
        url = url[:SOURCE_LONGEST]
        if url not in seen:
            seen.add(url)
            kept.append(url)
            if len(kept) >= SOURCES_MOST:
                break
    return kept
# Anthropic's web search: the plain search (its direct caller, no code execution), and the older type a
# request falls back on once when the first is refused; pauses (pause_turn) answered at most
SEARCH_TOOLS = ({"type": "web_search_20260209", "name": "web_search", "allowed_callers": ["direct"]},
                {"type": "web_search_20250305", "name": "web_search"})
PAUSES_MOST = 5
# the providers whose web search the calendar uses (Gemini's: later; an own address has none)
SEARCHERS = ("anthropic", "openai")
# a call of a tool: its id (the provider's, or one made here), name, arguments (a dict; None when they
# were no JSON object)
Call = collections.namedtuple("Call", "id name arguments")


class ProviderError(Exception):
    """a request that brought no answer: outcome is one of OUTCOMES (status: the HTTP status, or None)"""

    def __init__(self, outcome, status=None, used=None):
        super().__init__(outcome)
        # (used: what the provider had reported as used before it failed, {"in", "cached", "out"};
        # searches: of a search, those it had run before it failed)
        self.outcome, self.status, self.used, self.searches = outcome, status, used, None


def plain_http(host):
    """whether `host` may be spoken to without TLS: this computer or a private network's address"""
    if host.lower() in ("localhost",):
        return True
    try:
        address = ipaddress.ip_address(host.strip("[]"))
    except ValueError:
        return False
    # (0.0.0.0 and :: name no computer: not a private address)
    if address.is_unspecified:
        return False
    return address.is_loopback or address.is_private and not address.is_global


def check_address(text):
    """An own address as the player typed it, made whole: (base without a trailing slash, whether it
    goes without TLS). Without a scheme: http for this computer and private addresses, else https.
    ValueError("bad_address") for none that could be, ValueError("plain_public") for plain http to
    anywhere else."""
    if not isinstance(text, str):
        raise ValueError("bad_address")
    text = text.strip()
    if not text or len(text) > 300 or any(c.isspace() for c in text):
        raise ValueError("bad_address")
    if "://" not in text:
        host = urllib.parse.urlsplit("//" + text).hostname or ""
        text = ("http://" if plain_http(host) else "https://") + text
    try:
        parts = urllib.parse.urlsplit(text)
        parts.port  # (raises for a port that is none)
    except ValueError:
        raise ValueError("bad_address") from None
    if parts.scheme not in ("http", "https") or not parts.hostname or parts.username or parts.password or parts.query or parts.fragment:
        raise ValueError("bad_address")
    if parts.scheme == "http" and not plain_http(parts.hostname):
        raise ValueError("plain_public")
    return f"{parts.scheme}://{parts.netloc}{parts.path.rstrip('/')}", parts.scheme == "http"


class Link:
    """HTTP to one base address. One request at a time; abort() (from another thread) breaks the one
    under way off, and every request after it."""

    def __init__(self, base):
        parts = urllib.parse.urlsplit(base)
        self.https = parts.scheme == "https"
        self.host, self.port = parts.hostname, parts.port
        self.prefix = parts.path.rstrip("/")
        self.lock = threading.Lock()
        self.connection = None
        self.aborted = threading.Event()

    def abort(self):
        self.aborted.set()
        with self.lock:
            connection = self.connection
        sock = connection.sock if connection is not None else None
        if sock is not None:
            try:
                sock.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            # (on Windows a read under way in another thread ends only when its handle is closed; the
            # socket's own close waits for the response's file to let go of it, so the handle is taken
            # from it and closed here)
            try:
                socket.close(sock.detach())
            except (OSError, ValueError):
                pass

    def stopped(self, connection=None):
        """ProviderError "stopped" (the connection closed first) once abort() was called"""
        if self.aborted.is_set():
            if connection is not None:
                connection.close()
            raise ProviderError("stopped")

    def open(self, method, path, headers, body=None, quiet=QUIET_MOST):
        """the response to one request (its status and headers read, its body not yet); ProviderError
        "no_connection" when there is none, "stopped" after abort(). The connection is made with a
        timeout of its own (CONNECT_MOST); an abort() while it is being made (a name looked up, a
        handshake: no socket to close yet) is seen once it stands, and nothing is sent then."""
        self.stopped()
        if self.https:
            connection = http.client.HTTPSConnection(self.host, self.port, timeout=CONNECT_MOST, context=ssl.create_default_context())
        else:
            connection = http.client.HTTPConnection(self.host, self.port, timeout=CONNECT_MOST)
        with self.lock:
            self.connection = connection
        data = None if body is None else json.dumps(body, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        try:
            connection.connect()
            self.stopped(connection)
            connection.sock.settimeout(quiet)
            connection.request(method, self.prefix + path, body=data, headers=dict(headers, **({"Content-Type": "application/json"} if data else {})))
            response = connection.getresponse()
        except (OSError, http.client.HTTPException, ssl.SSLError, AttributeError):
            connection.close()
            raise ProviderError("stopped" if self.aborted.is_set() else "no_connection") from None
        self.stopped(connection)
        return response

    def done(self, response):
        """a response and its connection closed (the response too: it holds the socket)"""
        with self.lock:
            connection, self.connection = self.connection, None
        try:
            response.close()
        except (OSError, http.client.HTTPException, ssl.SSLError, AttributeError):
            pass
        if connection is not None:
            connection.close()

    def read(self, response):
        """all of a response's body (at most ANSWER_MOST bytes)"""
        try:
            self.stopped()
            body = response.read(ANSWER_MOST + 1)
        except (OSError, http.client.HTTPException, ssl.SSLError, AttributeError):
            raise ProviderError("stopped" if self.aborted.is_set() else "no_connection") from None
        finally:
            self.done(response)
        self.stopped()
        if len(body) > ANSWER_MOST:
            raise ProviderError("unexpected", response.status)
        return body

    def wait(self, seconds):
        """a pause between two tries; True when it was broken off"""
        return self.aborted.wait(seconds)


def _json(body):
    try:
        found = json.loads(body.decode("utf-8"))
    except (UnicodeDecodeError, ValueError, RecursionError):
        return None
    return found


def _number(value):
    return value if isinstance(value, int) and not isinstance(value, bool) and value >= 0 else 0


def _retry_after(response, attempt):
    try:
        seconds = float(response.getheader("retry-after") or "")
    except ValueError:
        seconds = 2.0 * (attempt + 1)
    return min(max(seconds, 0.5), RETRY_WAIT_MOST)


def lean_schema(schema, upper=False):
    """a tool's schema with only what every provider takes (type, description, properties, required,
    enum, items); its bounds and pattern said in its description (the tools check them anyway, and say
    what was wrong). upper: the types in capitals (Gemini's OpenAPI form)."""
    out = {}
    kind = schema.get("type")
    if kind:
        out["type"] = kind.upper() if upper else kind
    said = [schema["description"]] if schema.get("description") else []
    for name, words in (("minLength", "at least {} characters"), ("maxLength", "at most {} characters"),
                        ("minimum", "at least {}"), ("maximum", "at most {}"), ("pattern", "matching {}")):
        if name in schema:
            said.append(words.format(schema[name]))
    if said:
        out["description"] = "; ".join(said)
    if "enum" in schema:
        out["enum"] = list(schema["enum"])
    if "items" in schema:
        out["items"] = lean_schema(schema["items"], upper)
    if kind == "object":
        out["properties"] = {name: lean_schema(each, upper) for name, each in schema.get("properties", {}).items()}
        if schema.get("required"):
            out["required"] = list(schema["required"])
    return out


def _arguments(text):
    """a call's arguments as a dict; None when they are no JSON object"""
    if isinstance(text, dict):
        return text
    if not isinstance(text, str):
        return None
    if not text.strip():
        return {}
    found = _json(text.encode("utf-8"))
    return found if isinstance(found, dict) else None


class Adapter:
    """what the four have in common: the link, the key, the model, tries again after a busy provider"""

    name = ""

    def __init__(self, key, model, base=None):
        self.key, self.model = key, model
        self.link = Link(base or BASES[self.name])

    def headers(self):
        return {}

    def classify(self, status, body):
        return _common(status)

    def tries(self, outcome):
        """how often a request that failed so is tried again (busy, a rate limit: RETRIES)"""
        return RETRIES if outcome in ("busy", "rate_limit") else 0

    def again(self, outcome, response, attempt):
        """whether to try once more after `outcome` (having waited, retry-after bounded); ProviderError
        "stopped" when the wait was broken off"""
        if attempt >= self.tries(outcome):
            return False
        if self.link.wait(_retry_after(response, attempt)):
            raise ProviderError("stopped")
        return True

    def request(self, method, path, body=None):
        """the parsed JSON answer of a request (tried again after a busy provider or a rate limit);
        ProviderError when it failed"""
        for attempt in range(RETRIES + 1):
            response = self.link.open(method, path, self.headers(), body)
            data = self.link.read(response)
            if 200 <= response.status < 300:
                found = _json(data)
                if not isinstance(found, dict):
                    raise ProviderError("unexpected", response.status)
                return found
            outcome = self.classify(response.status, _json(data) or {})
            if self.again(outcome, response, attempt):
                continue
            raise ProviderError(outcome, response.status)
        raise ProviderError("busy")

    def valid_models(self, found):
        return [m for m in found if isinstance(m, str) and MODEL_ID.fullmatch(m)][:MODELS_MOST]


def _common(status):
    if status == 401:
        return "wrong_key"
    if status == 403:
        return "not_allowed"
    if status == 402:
        return "no_credit"
    if status == 404:
        return "model_unknown"
    if status == 429:
        return "rate_limit"
    if status in (400, 413, 422):
        return "bad_request"
    if status >= 500:
        return "busy"
    return "unexpected"


def _error_of(body):
    error = body.get("error") if isinstance(body, dict) else None
    return error if isinstance(error, dict) else {}


# --- Anthropic ------------------------------------------------------------------------------------

class Anthropic(Adapter):
    """Anthropic's Messages API, streamed (Server-Sent Events, read a line at a time). No thinking
    field is sent (each model's default: adaptive where it has it), nor any sampling field or a
    tool_choice (forced use is refused by the newest models). The system text carries a cache mark,
    which covers the tools too (they come before it); the request asks for automatic caching of the
    growing conversation. An empty turn of the model's is never put into the conversation (an empty
    assistant message is refused): what is said next goes at the end of the last user message."""

    name = "anthropic"
    # (which of SEARCH_TOOLS the search uses: the first, till it is refused once)
    search_tool = 0

    def headers(self):
        return {"x-api-key": self.key, "anthropic-version": ANTHROPIC_VERSION}

    def classify(self, status, body):
        error = _error_of(body)
        kind = error.get("type")
        details = error.get("details") if isinstance(error.get("details"), dict) else {}
        if status == 429 and details.get("error_code") == "enforced_spend_limit_reached":
            return "no_credit"
        if status == 402 or kind == "billing_error":
            return "no_credit"
        # (the one place where a word of the message decides: a new account without credit is refused
        # with 400 invalid_request_error, whose type says nothing of it; its message says "credit balance".
        # The message is only looked at for that, never shown or kept)
        message = error.get("message")
        if status == 400 and kind == "invalid_request_error" and isinstance(message, str) and "credit balance" in message.lower():
            return "no_credit"
        if status == 529 or kind == "overloaded_error":
            return "busy"
        return _common(status)

    def begin(self, system, tools, opening):
        return {"system": [{"type": "text", "text": system, "cache_control": {"type": "ephemeral"}}],
                "tools": [{"name": n, "description": d, "input_schema": s} for n, d, s in tools],
                "messages": [{"role": "user", "content": opening}]}

    def body(self, conversation, most_out, stream=True):
        body = {"model": self.model, "max_tokens": most_out, "system": conversation["system"], "messages": conversation["messages"],
                "cache_control": {"type": "ephemeral"}}
        if conversation["tools"]:
            body["tools"] = conversation["tools"]
        if stream:
            body["stream"] = True
        return body

    @staticmethod
    def used_of(usage):
        """what a message's usage counts, as a Turn's used"""
        return {"in": _number(usage.get("input_tokens")) + _number(usage.get("cache_creation_input_tokens")),
                "cached": _number(usage.get("cache_read_input_tokens")), "out": _number(usage.get("output_tokens"))}

    def send(self, conversation, most_out):
        body = self.body(conversation, most_out)
        message, spent = self.message(body)
        blocks = message["content"]
        if blocks:
            conversation["messages"].append({"role": "assistant", "content": blocks})
        text = "\n".join(b.get("text", "") for b in blocks if b.get("type") == "text").strip()
        calls = [Call(b.get("id"), b.get("name"), b.get("input") if isinstance(b.get("input"), dict) and b.get("id") not in message["bad"] else None)
                 for b in blocks if b.get("type") == "tool_use"]
        stop = {"end_turn": "done", "stop_sequence": "done", "tool_use": "tools", "max_tokens": "cut_off",
                "model_context_window_exceeded": "cut_off", "refusal": "declined", "pause_turn": "again"}.get(message["stop_reason"], "done")
        used = self.used_of(message["usage"])
        return Turn(text, calls, stop, {name: used[name] + spent[name] for name in used})

    def search(self, system, query, most_out, most_searches):
        """One search with the provider's web search alone (no tool of ours): the plain search of
        SEARCH_TOOLS[0] (its direct caller), and where the first request is refused (400) once more with
        the older type, remembered for the adapter. A pause (pause_turn) is answered by sending the
        assistant's content back unchanged, PAUSES_MOST times at most (its blocks joined in one assistant
        message). Sources: the web_search_result entries' and the text's citations' addresses; a
        web_search_tool_result_error is counted by its code. Searches: usage.server_tool_use (where it
        does not say, the server_tool_use blocks). The cap holds for the whole search: each request may
        run what is left of it; none left and paused again: cut off. The text: the text blocks after the
        last block of another kind, of the last answer (what was said between the searches stays out).
        Anything but a ProviderError never leaves it; a ProviderError carries what was used and the
        searches run till then (.used, .searches). The first request refused twice (status 400): ProviderError
        "search_refused"."""
        tally = {"used": {"in": 0, "cached": 0, "out": 0}, "searches": 0}
        try:
            return self._search(system, query, most_out, most_searches, tally)
        except ProviderError as error:
            error.used = {name: tally["used"][name] + int((error.used or {}).get(name) or 0) for name in tally["used"]}
            error.searches = tally["searches"]
            raise
        except Exception:  # (an answer shaped oddly: told as unexpected, never more)
            raise ProviderError("unexpected", used=dict(tally["used"])) from None

    def _search(self, system, query, most_out, most_searches, tally):
        conversation = {"system": [{"type": "text", "text": system}], "messages": [{"role": "user", "content": query}]}
        sources, failures, results, text = [], [], 0, ""
        # (the runs of text of all answers, a run ending at a block that is not text or with its answer)
        segments = []
        used = tally["used"]
        stop = "done"
        for pause in range(PAUSES_MOST + 1):
            left = most_searches - tally["searches"]
            if left <= 0:
                # (paused with no search left of the cap: ended as cut off)
                stop = "cut_off"
                break
            message, spent = self._search_request(conversation, most_out, left, pause == 0)
            for name in used:
                used[name] += spent[name] + self.used_of(message["usage"])[name]
            blocks = [block for block in message["content"] if isinstance(block, dict)]
            server = message["usage"].get("server_tool_use") if isinstance(message["usage"].get("server_tool_use"), dict) else None
            if server is not None and "web_search_requests" in server:
                tally["searches"] += _number(server.get("web_search_requests"))
            else:
                tally["searches"] += sum(1 for block in blocks if block.get("type") == "server_tool_use")
            last_other = max((i for i, block in enumerate(blocks) if block.get("type") != "text"), default=-1)
            text = "".join(str(block.get("text") or "") for block in blocks[last_other + 1:] if block.get("type") == "text")
            run = ""
            for block in blocks:
                if block.get("type") == "text":
                    run += str(block.get("text") or "")
                else:
                    segments.append(run)
                    run = ""
            segments.append(run)
            for block in blocks:
                kind = block.get("type")
                if kind == "text":
                    for citation in block.get("citations") if isinstance(block.get("citations"), list) else []:
                        if isinstance(citation, dict) and isinstance(citation.get("url"), str):
                            sources.append(citation["url"])
                elif kind == "web_search_tool_result":
                    content = block.get("content")
                    if isinstance(content, dict) and content.get("type") == "web_search_tool_result_error":
                        failures.append(str(content.get("error_code") or "unknown")[:40])
                    elif isinstance(content, list):
                        results += 1
                        sources += [entry["url"] for entry in content if isinstance(entry, dict) and isinstance(entry.get("url"), str)]
            reason = message["stop_reason"]
            if reason == "pause_turn" and pause < PAUSES_MOST and blocks:
                # (the assistant's content back unchanged; a second pause's blocks after the first's)
                messages = conversation["messages"]
                if messages[-1]["role"] == "assistant":
                    messages[-1]["content"] = list(messages[-1]["content"]) + blocks
                else:
                    messages.append({"role": "assistant", "content": blocks})
                continue
            stop = {"max_tokens": "cut_off", "model_context_window_exceeded": "cut_off", "refusal": "declined", "pause_turn": "cut_off"}.get(reason, "done")
            break
        # (the last answer's last run is the final text: the runs before it are the earlier ones)
        return Found(text.strip(), bounded_sources(sources), tally["searches"], failures, results, stop, dict(used), _runs(segments[:-1]))

    def _search_request(self, conversation, most_out, left, first):
        """one request of the search, max_uses what is left of the cap. The first request refused with
        status 400: once more with the older tool type (remembered only once that went through); refused
        again: ProviderError "search_refused". A later one refused: as any request."""
        def body(tool):
            return {"model": self.model, "max_tokens": most_out, "system": conversation["system"], "messages": conversation["messages"],
                    "tools": [dict(SEARCH_TOOLS[tool], max_uses=left)], "stream": True}
        try:
            return self.message(body(self.search_tool))
        except ProviderError as error:
            # (only a bad request falls back: no credit, say, does not)
            if not first or error.status != 400 or error.outcome != "bad_request":
                raise
            if self.search_tool != 0:
                raise ProviderError("search_refused", 400, error.used) from None
        try:
            found = self.message(body(1))
        except ProviderError as error:
            raise ProviderError("search_refused", 400, error.used) if error.status == 400 and error.outcome == "bad_request" else error from None
        self.search_tool = 1
        return found

    def message(self, body):
        """one request of the Messages API, streamed, tried again after a busy provider or an error event
        in the stream: (the message, what streams broken off on the way had used)"""
        message = None
        # (what streams broken off reported as used: counted with the answer, or with the failure)
        spent = {"in": 0, "cached": 0, "out": 0}
        for attempt in range(RETRIES + 1):
            response = self.link.open("POST", "/v1/messages", self.headers(), body, STREAM_QUIET_MOST)
            if 200 <= response.status < 300:
                try:
                    message = self.stream(response)
                    break
                except ProviderError as error:
                    for name in spent:
                        spent[name] += (error.used or {}).get(name, 0)
                    # (an error event in the middle of a stream: nothing of it was kept, so it is tried
                    # again as a busy provider is, within the same tries)
                    if error.status != "stream" or not self.again(error.outcome, response, attempt):
                        raise ProviderError(error.outcome, used=spent) from None
                    continue
            data = self.link.read(response)
            outcome = self.classify(response.status, _json(data) or {})
            if self.again(outcome, response, attempt):
                continue
            raise ProviderError(outcome, response.status, used=spent)
        if message is None:
            raise ProviderError("busy", used=spent)
        return message, spent

    def stream(self, response):
        """the message a stream told, whole: {content, stop_reason, usage}; a ProviderError of a stream
        broken off carries what it had reported as used (.used)"""
        usage = {}
        try:
            return self._stream(response, usage)
        except ProviderError as error:
            error.used = self.used_of(usage)
            raise

    def _stream(self, response, usage):
        blocks, partial, stop, size, ended, bad = {}, {}, None, 0, False, set()
        try:
            while True:
                self.link.stopped()
                try:
                    line = response.readline(ANSWER_MOST)
                except (OSError, http.client.HTTPException, ssl.SSLError):
                    raise ProviderError("stopped" if self.link.aborted.is_set() else "no_connection") from None
                if not line:
                    break
                size += len(line)
                if size > ANSWER_MOST:
                    raise ProviderError("unexpected", response.status)
                line = line.decode("utf-8", "replace").rstrip("\r\n")
                if not line.startswith("data:"):
                    continue
                event = _json(line[5:].strip().encode("utf-8"))
                if not isinstance(event, dict):
                    continue
                kind = event.get("type")
                if kind == "message_start":
                    usage.update((event.get("message") or {}).get("usage") or {})
                elif kind == "content_block_start":
                    block = dict(event.get("content_block") or {})
                    if block.get("type") == "tool_use":
                        partial[event.get("index")] = ""
                    blocks[event.get("index")] = block
                elif kind == "content_block_delta":
                    block, delta = blocks.get(event.get("index")), event.get("delta") or {}
                    if block is None:
                        continue
                    what = delta.get("type")
                    if what == "text_delta":
                        block["text"] = block.get("text", "") + str(delta.get("text", ""))
                    elif what == "input_json_delta":
                        partial[event.get("index")] = partial.get(event.get("index"), "") + str(delta.get("partial_json", ""))
                    elif what == "thinking_delta":
                        block["thinking"] = block.get("thinking", "") + str(delta.get("thinking", ""))
                    elif what == "signature_delta":
                        block["signature"] = block.get("signature", "") + str(delta.get("signature", ""))
                    elif what == "citations_delta" and isinstance(delta.get("citation"), dict):
                        # (a search's citation of a text block: kept with it, as it came; a block that
                        # began with citations null or of another shape gets a list first)
                        if not isinstance(block.get("citations"), list):
                            block["citations"] = []
                        block["citations"].append(delta["citation"])
                elif kind == "content_block_stop":
                    index = event.get("index")
                    if index in partial and index in blocks:
                        found = _arguments(partial.pop(index))
                        # (arguments that are no JSON object: the block goes back with the empty object
                        # it began as, and the call is answered with an error)
                        blocks[index]["input"] = found if found is not None else {}
                        if found is None:
                            bad.add(blocks[index].get("id"))
                elif kind == "message_delta":
                    stop = (event.get("delta") or {}).get("stop_reason") or stop
                    usage.update(event.get("usage") or {})
                elif kind == "message_stop":
                    ended = True
                    break
                elif kind == "error":
                    error = event.get("error") if isinstance(event.get("error"), dict) else {}
                    # (status "stream": the caller may try again)
                    raise ProviderError({"overloaded_error": "busy", "api_error": "busy", "rate_limit_error": "rate_limit"}.get(
                        error.get("type"), "unexpected"), "stream")
        finally:
            self.link.done(response)
        if not ended:
            raise ProviderError("stopped" if self.link.aborted.is_set() else "no_connection")
        content = [blocks[index] for index in sorted(i for i in blocks if isinstance(i, int))]
        return {"content": content, "stop_reason": stop, "usage": usage, "bad": bad}

    def give(self, conversation, turn, results, note=None):
        """the results of a turn's calls, and `note` (a line of the program's) as a text block after them"""
        conversation["messages"].append({"role": "user", "content": [
            dict({"type": "tool_result", "tool_use_id": call_id, "content": text}, **({"is_error": True} if failed else {}))
            for call_id, text, failed in results]})
        if note:
            self.say(conversation, note)

    def say(self, conversation, text):
        """a line of the program's: a text block at the end of the last user message (after its tool
        results) when the model's last turn was empty and so not kept, else a user message of its own"""
        messages = conversation["messages"]
        if messages and messages[-1]["role"] == "user":
            last = messages[-1]
            content = [{"type": "text", "text": last["content"]}] if isinstance(last["content"], str) else list(last["content"])
            last["content"] = content + [{"type": "text", "text": text}]
        else:
            messages.append({"role": "user", "content": text})

    def models(self):
        found, after = [], None
        for _ in range(PAGES_MOST):
            page = self.request("GET", "/v1/models?limit=100" + (f"&after_id={urllib.parse.quote(after)}" if after else ""))
            data = page.get("data") if isinstance(page.get("data"), list) else []
            found += [m.get("id") for m in data if isinstance(m, dict)]
            after = page.get("last_id")
            if not page.get("has_more") or not isinstance(after, str):
                break
        return self.valid_models(found)


# --- OpenAI's Responses API -----------------------------------------------------------------------

class OpenAI(Adapter):
    """OpenAI's Responses API: the whole running input sent each round (the output's items appended as
    they came, then the results), store false (nothing of the player's kept at OpenAI for later
    requests), function tools not strict (strict wants every argument required)."""

    name = "openai"
    # (whether the search goes without max_tool_calls: once it was refused with it)
    no_max_calls = False

    def headers(self):
        return {"Authorization": "Bearer " + self.key}

    def classify(self, status, body):
        error = _error_of(body)
        if error.get("code") in ("insufficient_quota", "credit_balance_exhausted") or error.get("type") in ("insufficient_quota", "credit_balance_exhausted"):
            return "no_credit"
        if error.get("code") == "model_not_found":
            return "model_unknown"
        return _common(status)

    def begin(self, system, tools, opening):
        return {"instructions": system, "fallback": False,
                "tools": [{"type": "function", "name": n, "description": d, "parameters": s, "strict": False} for n, d, s in tools],
                "input": [{"role": "user", "content": opening}]}

    def send(self, conversation, most_out):
        def body():
            out = {"model": self.model, "instructions": conversation["instructions"],
                   "input": openai_input(conversation["input"], conversation["fallback"]),
                   "max_output_tokens": max(16, most_out), "store": False, "include": OPENAI_INCLUDE}
            if conversation["tools"]:
                out["tools"] = conversation["tools"]
            return out
        try:
            answer = self.request("POST", "/responses", body())
        except ProviderError as error:
            # (a later round refused: once more as openai_input's fallback says, and so for the rest of the run)
            if error.outcome != "bad_request" or conversation["fallback"] or len(conversation["input"]) < 2:
                raise
            conversation["fallback"] = True
            answer = self.request("POST", "/responses", body())
        if answer.get("status") == "failed" or answer.get("error"):
            raise ProviderError("unexpected")
        output = [item for item in answer.get("output") or [] if isinstance(item, dict)]
        conversation["input"] += output
        texts, calls, refused = [], [], False
        for item in output:
            if item.get("type") == "message":
                for part in item.get("content") or []:
                    if isinstance(part, dict) and part.get("type") == "output_text":
                        texts.append(str(part.get("text", "")))
                    elif isinstance(part, dict) and part.get("type") == "refusal":
                        refused = True
            elif item.get("type") == "function_call":
                calls.append(Call(item.get("call_id"), item.get("name"), _arguments(item.get("arguments"))))
        status = answer.get("status")
        reason = (answer.get("incomplete_details") or {}).get("reason") if isinstance(answer.get("incomplete_details"), dict) else None
        if refused or reason == "content_filter":
            stop = "declined"
        elif status == "incomplete":
            stop = "cut_off"
        else:
            stop = "tools" if calls else "done"
        used = answer.get("usage") if isinstance(answer.get("usage"), dict) else {}
        details = used.get("input_tokens_details") if isinstance(used.get("input_tokens_details"), dict) else {}
        cached = _number(details.get("cached_tokens"))
        return Turn("\n".join(texts).strip(), calls, stop,
                    {"in": max(0, _number(used.get("input_tokens")) - cached), "cached": cached, "out": _number(used.get("output_tokens"))})

    def search(self, system, query, most_out, most_searches):
        """One search with the provider's web search alone (no tool of ours): its sources asked for
        (include), max_tool_calls as the cap, and where the request is refused (status 400) once more
        without that field (remembered once that went through); refused again: ProviderError
        "search_refused". Sources: the calls' sources and the url_citation annotations (_searched).
        Anything but a ProviderError never leaves it."""
        body = {"model": self.model, "instructions": system, "input": [{"role": "user", "content": query}],
                "tools": [{"type": "web_search", "search_context_size": "medium"}], "include": ["web_search_call.action.sources"],
                "max_output_tokens": max(16, most_out), "store": False}
        if not self.no_max_calls:
            body["max_tool_calls"] = most_searches
        try:
            answer = self.request("POST", "/responses", body)
        except ProviderError as error:
            if error.status != 400:
                raise
            if self.no_max_calls:
                raise ProviderError("search_refused", 400) from None
            body.pop("max_tool_calls", None)
            try:
                answer = self.request("POST", "/responses", body)
            except ProviderError as again:
                raise ProviderError("search_refused", 400) if again.status == 400 else again from None
            # (remembered only once the request without it went through)
            self.no_max_calls = True
        try:
            return self._searched(answer)
        except ProviderError:
            raise
        except Exception:  # (an answer shaped oddly: told as unexpected, never more)
            raise ProviderError("unexpected") from None

    def _searched(self, answer):
        """a search's answer read: every item by its type, every list checked to be one. Searches: the
        web_search_call items whose action is a search (one without a readable action counts as one;
        open_page and find_in_page do not). The text: the last message item's. A status other than
        completed: cut off (failed: unexpected)"""
        status = answer.get("status")
        if status == "failed" or answer.get("error"):
            raise ProviderError("unexpected")
        sources, failures, searches, results, texts, refused = [], [], 0, 0, [], False
        # (the earlier message items' texts)
        earlier = []
        output = answer.get("output") if isinstance(answer.get("output"), list) else []
        for item in output:
            if not isinstance(item, dict):
                continue
            if item.get("type") == "web_search_call":
                action = item.get("action") if isinstance(item.get("action"), dict) else None
                kind = action.get("type") if action is not None else None
                if action is None or not isinstance(kind, str) or kind == "search":
                    searches += 1
                    if item.get("status") == "failed":
                        failures.append("failed")
                    else:
                        results += 1
                for source in action.get("sources") if action is not None and isinstance(action.get("sources"), list) else []:
                    if isinstance(source, dict) and isinstance(source.get("url"), str):
                        sources.append(source["url"])
            elif item.get("type") == "message":
                if texts:
                    earlier.append("\n".join(texts))
                texts, refused = [], False
                for part in item.get("content") if isinstance(item.get("content"), list) else []:
                    if not isinstance(part, dict):
                        continue
                    if part.get("type") == "output_text":
                        texts.append(str(part.get("text") or ""))
                        for note in part.get("annotations") if isinstance(part.get("annotations"), list) else []:
                            if isinstance(note, dict) and note.get("type") == "url_citation" and isinstance(note.get("url"), str):
                                sources.append(note["url"])
                    elif part.get("type") == "refusal":
                        refused = True
        text = "\n".join(texts).strip()
        details = answer.get("incomplete_details") if isinstance(answer.get("incomplete_details"), dict) else {}
        if refused or details.get("reason") == "content_filter":
            stop = "declined"
        elif status in ("completed", None) and (text or status == "completed"):
            stop = "done"
        else:
            # (incomplete, cancelled, in progress, or no status and no text: never done with an empty text)
            stop = "cut_off"
        used = answer.get("usage") if isinstance(answer.get("usage"), dict) else {}
        tokens = used.get("input_tokens_details") if isinstance(used.get("input_tokens_details"), dict) else {}
        cached = _number(tokens.get("cached_tokens"))
        return Found(text, bounded_sources(sources), searches, failures, results, stop,
                     {"in": max(0, _number(used.get("input_tokens")) - cached), "cached": cached, "out": _number(used.get("output_tokens"))},
                     _runs(earlier))

    def give(self, conversation, turn, results, note=None):
        conversation["input"] += [{"type": "function_call_output", "call_id": call_id, "output": text} for call_id, text, _ in results]
        if note:
            self.say(conversation, note)

    def say(self, conversation, text):
        # (an empty output added nothing: a user item after the last one is taken as it is)
        conversation["input"].append({"role": "user", "content": text})

    def models(self):
        answer = self.request("GET", "/models")
        return self.valid_models(sorted(m.get("id") for m in answer.get("data") or [] if isinstance(m, dict) and isinstance(m.get("id"), str)))


# UNPROVEN until a real key is tried, both of them, kept here in one place: with store false the
# output's reasoning items can go back in the next round only with their encrypted content, which
# OPENAI_INCLUDE asks for (the items are echoed as they came); and should a later round still be
# refused (400), it is sent once more (and so on for the rest of the run) without the reasoning items
# and without the ids of the other items (ids of items that were not stored point at nothing).
OPENAI_INCLUDE = ["reasoning.encrypted_content"]


def openai_input(items, fallback):
    """the input items as sent: as they came, or (fallback) without reasoning items and ids"""
    if not fallback:
        return items
    return [{k: v for k, v in item.items() if k != "id"} for item in items if isinstance(item, dict) and item.get("type") != "reasoning"]


# --- an own address: OpenAI's Chat Completions ----------------------------------------------------

class Chat(Adapter):
    """Any server that speaks OpenAI's Chat Completions (OpenRouter, a local model): the assistant's
    message kept as it came, the results as tool messages. max_completion_tokens first; a server that
    refuses it is asked again with max_tokens (and so on for the rest of the run)."""

    name = "custom"

    def __init__(self, key, model, base):
        super().__init__(key, model, base)
        self.old_limit = False

    def headers(self):
        return {"Authorization": "Bearer " + self.key} if self.key else {}

    def classify(self, status, body):
        error = _error_of(body)
        if error.get("code") in ("insufficient_quota",) or error.get("type") in ("insufficient_quota",):
            return "no_credit"
        return _common(status)

    def begin(self, system, tools, opening):
        return {"messages": [{"role": "system", "content": system}, {"role": "user", "content": opening}],
                "tools": [{"type": "function", "function": {"name": n, "description": d, "parameters": lean_schema(s)}} for n, d, s in tools]}

    def send(self, conversation, most_out):
        def body():
            out = {"model": self.model, "messages": conversation["messages"], ("max_tokens" if self.old_limit else "max_completion_tokens"): most_out}
            if conversation["tools"]:
                out["tools"] = conversation["tools"]
            return out
        try:
            answer = self.request("POST", "/chat/completions", body())
        except ProviderError as error:
            if error.outcome != "bad_request" or self.old_limit:
                raise
            self.old_limit = True
            answer = self.request("POST", "/chat/completions", body())
        choices = answer.get("choices")
        if not isinstance(choices, list) or not choices or not isinstance(choices[0], dict) or not isinstance(choices[0].get("message"), dict):
            raise ProviderError("unexpected")
        message = choices[0]["message"]
        calls, sent = [], []
        for call in message.get("tool_calls") if isinstance(message.get("tool_calls"), list) else []:
            if isinstance(call, dict) and isinstance(call.get("function"), dict):
                calls.append(Call(call.get("id"), call["function"].get("name"), _arguments(call["function"].get("arguments"))))
                sent.append(call)
        # (only what the API knows of an assistant's message goes back: its role, its words, its calls;
        # an empty one not at all)
        content = message.get("content") if isinstance(message.get("content"), str) else None
        if content or sent:
            kept = {"role": "assistant", "content": content}
            if sent:
                kept["tool_calls"] = sent
            conversation["messages"].append(kept)
        reason = choices[0].get("finish_reason")
        stop = "declined" if reason == "content_filter" else "tools" if calls else "cut_off" if reason == "length" else "done"
        used = answer.get("usage") if isinstance(answer.get("usage"), dict) else {}
        details = used.get("prompt_tokens_details") if isinstance(used.get("prompt_tokens_details"), dict) else {}
        cached = _number(details.get("cached_tokens"))
        return Turn(content.strip() if content else "", calls, stop,
                    {"in": max(0, _number(used.get("prompt_tokens")) - cached), "cached": cached, "out": _number(used.get("completion_tokens"))})

    def give(self, conversation, turn, results, note=None):
        conversation["messages"] += [{"role": "tool", "tool_call_id": call_id, "content": text} for call_id, text, _ in results]
        if note:
            self.say(conversation, note)

    def say(self, conversation, text):
        """a line of the program's: added to the last user message when the model's turn was empty
        (and so not kept), else a user message of its own"""
        last = conversation["messages"][-1]
        if last["role"] == "user" and isinstance(last["content"], str):
            last["content"] += "\n\n" + text
        else:
            conversation["messages"].append({"role": "user", "content": text})

    def models(self):
        answer = self.request("GET", "/models")
        return self.valid_models(sorted(m.get("id") for m in answer.get("data") or [] if isinstance(m, dict) and isinstance(m.get("id"), str)))


# --- Google Gemini --------------------------------------------------------------------------------

class Gemini(Adapter):
    """Google's Gemini API (generateContent): the model's turn appended unchanged (its thought
    signatures go back exactly as they came), the results as functionResponse parts of a user turn.
    The key in its header, never in the address."""

    name = "gemini"

    def headers(self):
        return {"x-goog-api-key": self.key}

    def classify(self, status, body):
        error = _error_of(body)
        reasons = {d.get("reason") for d in error.get("details") or [] if isinstance(d, dict)}
        if "API_KEY_INVALID" in reasons or error.get("status") == "UNAUTHENTICATED":
            return "wrong_key"
        if status == 429 or error.get("status") == "RESOURCE_EXHAUSTED":
            # (a rate limit and a quota used up look alike)
            return "limit"
        if error.get("status") == "PERMISSION_DENIED":
            return "not_allowed"
        return _common(status)

    def begin(self, system, tools, opening):
        declared = []
        for name, description, schema in tools:
            entry = {"name": name, "description": description}
            if schema.get("properties"):
                entry["parameters"] = lean_schema(schema, upper=True)
            declared.append(entry)
        return {"system": system, "system_in_turn": False, "made": 0,
                "tools": [{"functionDeclarations": declared}] if declared else [],
                "contents": [{"role": "user", "parts": [{"text": opening}]}]}

    def send(self, conversation, most_out):
        def body():
            contents = conversation["contents"]
            out = {"contents": contents, "generationConfig": {"maxOutputTokens": most_out}}
            if conversation["system_in_turn"]:
                first = dict(contents[0], parts=[{"text": conversation["system"]}] + list(contents[0]["parts"]))
                out["contents"] = [first] + contents[1:]
            else:
                out["systemInstruction"] = {"parts": [{"text": conversation["system"]}]}
            if conversation["tools"]:
                out["tools"] = conversation["tools"]
            return out
        path = f"/models/{urllib.parse.quote(self.model, safe='._-')}:generateContent"
        try:
            answer = self.request("POST", path, body())
        except ProviderError as error:
            # (a server that does not take the system instruction: once, with it as the first words)
            if error.outcome != "bad_request" or conversation["system_in_turn"] or len(conversation["contents"]) > 1:
                raise
            conversation["system_in_turn"] = True
            answer = self.request("POST", path, body())
        feedback = answer.get("promptFeedback") if isinstance(answer.get("promptFeedback"), dict) else {}
        candidates = answer.get("candidates")
        if feedback.get("blockReason") or not isinstance(candidates, list) or not candidates or not isinstance(candidates[0], dict):
            if feedback.get("blockReason"):
                return Turn("", [], "declined", self.used(answer))
            raise ProviderError("unexpected")
        candidate = candidates[0]
        content = candidate.get("content") if isinstance(candidate.get("content"), dict) else None
        texts, calls = [], []
        # (a turn without parts is not kept: a model turn with nothing in it is refused)
        if content is not None and content.get("parts"):
            conversation["contents"].append(content)
            for part in content.get("parts") or []:
                if not isinstance(part, dict):
                    continue
                if isinstance(part.get("functionCall"), dict):
                    call = part["functionCall"]
                    conversation["made"] += 1
                    # (a call without an id: one made here, never echoed back)
                    calls.append(Call(call.get("id") if isinstance(call.get("id"), str) else f"~{conversation['made']}",
                                      call.get("name"), call.get("args") if isinstance(call.get("args"), dict) else {} if call.get("args") is None else None))
                elif isinstance(part.get("text"), str) and not part.get("thought"):
                    texts.append(part["text"])
        reason = candidate.get("finishReason")
        if reason in (None, "STOP", "FINISH_REASON_UNSPECIFIED"):
            stop = "tools" if calls else "done"
        elif reason == "MAX_TOKENS":
            stop = "cut_off"
        elif reason in ("MALFORMED_FUNCTION_CALL", "MISSING_THOUGHT_SIGNATURE", "UNEXPECTED_TOOL_CALL"):
            raise ProviderError("unexpected")
        else:
            stop = "declined"
        return Turn("".join(texts).strip(), calls, stop, self.used(answer))

    @staticmethod
    def used(answer):
        meta = answer.get("usageMetadata") if isinstance(answer.get("usageMetadata"), dict) else {}
        cached = _number(meta.get("cachedContentTokenCount"))
        return {"in": max(0, _number(meta.get("promptTokenCount")) - cached), "cached": cached,
                "out": _number(meta.get("candidatesTokenCount")) + _number(meta.get("thoughtsTokenCount"))}

    def tries(self, outcome):
        # (429: a rate limit or a quota used up; one more try, after the wait the answer asks for)
        return min(1, RETRIES) if outcome == "limit" else super().tries(outcome)

    def give(self, conversation, turn, results, note=None):
        names = {call.id: call.name for call in turn.calls}
        parts = []
        for call_id, text, failed in results:
            answer = {"name": names.get(call_id), "response": {"error" if failed else "result": text}}
            if not str(call_id).startswith("~"):
                answer["id"] = call_id
            parts.append({"functionResponse": answer})
        conversation["contents"].append({"role": "user", "parts": parts})
        if note:
            self.say(conversation, note)

    def say(self, conversation, text):
        """a line of the program's: a text part at the end of the last user turn (after its function
        responses) when the model's turn was empty and so not kept, else a user turn of its own"""
        last = conversation["contents"][-1]
        if last.get("role") == "user":
            last["parts"] = list(last["parts"]) + [{"text": text}]
        else:
            conversation["contents"].append({"role": "user", "parts": [{"text": text}]})

    def models(self):
        found, token = [], None
        for _ in range(PAGES_MOST):
            page = self.request("GET", "/models?pageSize=100" + (f"&pageToken={urllib.parse.quote(token)}" if token else ""))
            for model in page.get("models") or []:
                if isinstance(model, dict) and "generateContent" in (model.get("supportedGenerationMethods") or []) and isinstance(model.get("name"), str):
                    found.append(model["name"].removeprefix("models/"))
            token = page.get("nextPageToken")
            if not isinstance(token, str) or not token:
                break
        return self.valid_models(found)


KINDS = {"anthropic": Anthropic, "openai": OpenAI, "gemini": Gemini, "custom": Chat}


def make(provider, key, model, address=None):
    """the adapter of a provider (custom: at `address`, as check_address made it whole)"""
    if provider == "custom":
        return Chat(key, model, address)
    return KINDS[provider](key, model)


def test_turn(adapter):
    """One short request without tools, to tell whether key and model work: None when they do (an
    answer cut short counts: it came), else ProviderError."""
    conversation = adapter.begin("Answer with one word.", [], "Say OK.")
    adapter.send(conversation, TEST_OUT)
