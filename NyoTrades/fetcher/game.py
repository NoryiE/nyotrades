"""The games the companion serves, in one place.

Everything that differs between games stands in the game's own module (forever.py, retail.py): its
source of auctions (SOURCE, KINDS, House, item_key), its houses (house, house_id, house_words,
house_fields, house_table), its figures (CUT, HOURS, TIME_LEFT_SECONDS) and how texts for an AI provider
name it (TITLE, REALMS). Another game is another module with the same names, put into GAMES.

CURRENT is the game config.json, the AI and the MCP server go by: Forever. The other modules take what
they need of it once, at module level. Retail is served beside it by markets.py and fetch.py, a store a
realm, never through config.json (data/retail.json says which realms).
"""

import forever
import retail

# the games by their names (Data.lua's "game")
GAMES = {forever.GAME: forever, retail.GAME: retail}
# the game config.json, the AI and the MCP server go by
CURRENT = forever


def of(name):
    """The module of a game by its name; ValueError for a game there is none of."""
    if name not in GAMES:
        raise ValueError(f"Unknown game {name!r}: one of {', '.join(GAMES)}.")
    return GAMES[name]
