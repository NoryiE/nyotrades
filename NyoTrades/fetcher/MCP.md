# NyoTrades for your AI (MCP server)

`mcp_server.py` lets an AI app such as Claude read the auction-house data the NyoTrades companion
has collected, and leave you one piece of written advice. It talks the Model Context Protocol (MCP)
over stdin/stdout: the AI app starts it when it needs it and stops it afterwards. You do not
start it yourself, and it does not need the companion window to be open. It uses the data the
companion has already saved, so the data is only as fresh as the companion's last look.

It needs only Python, the same Python the companion uses. Nothing extra to install.

## What the AI can read

| Tool | What it returns |
|---|---|
| `overview` | Your auction houses and region, how fresh each source is (the program's own auction lists, Forever AH, TradeSkillMaster files), how many journal and ledger lines there are, when the companion last looked, and whether an advice or an event advice is set |
| `find_items` | Item IDs by part of their name (up to 50) |
| `item` | One item, per house: price now, usual price, up to 30 days of daily history, Forever AH and TradeSkillMaster figures, a current deal, how many units are listed and gone each day, what single auctions of it did (probable sale prices, flips, with a trust), its weekly pattern if it has one (the weekday to buy and to sell, how many weeks it rests on, how past buy-and-sell cycles did) |
| `market` | The market outlook: price index, biggest movers, picks, what turns over most, price level over 30 days |
| `market_weeks` | The market over the weeks, per house: the 15 items that turn over most and up to 10 that rose and 10 that fell most, each with its median market of the last 7 days against 22 to 35 days ago, units gone a day last week and 5 weeks ago, the days each window has (under 5: thin), Forever AH's 14-day market against its 60-day historical (items without a random ending); the house's price level by week. With fewer than 5 weeks of history it says so and gives what there is |
| `deals` | The current deals (up to 50 per house) |
| `my_trading` | Your purchases, sales and returned auctions from the addon's ledger, per item (up to 90 days) |
| `my_stock` | What your characters hold and their gold: per character its house, gold and when it was written; the 30 holdings worth most (bags, bank, own auctions up) with the addon's own verdict on each; the watched items no one holds |
| `my_item` | One item as you have it: units per character and place, the addon's verdict on it per house with the figures it rests on (price judged, usual price, sold a day, price to sell at, what you paid, trend), your gold, and your purchases, sales and returns of it (up to 90 days) |
| `item` (research) | Where the companion's own AI researched the item: its note (what the piece is, who looks for such a piece: sought, few, low or unknown, for which classes and levels, which endings fit), its sources, when, by which model, with or without a web search and the game's values |
| `calendar` | The game's announced events for the next 8 weeks as the companion's own search found them: date, days to it, title, kind, certainty (confirmed, announced, rumour) and the source page, and whether the source was checked against the search; for an event that is no rumour, the plan the companion's AI wrote for it with its items |
| `advice_record` | What came of the addon's own advice: the outcomes, suggested rule values and the record of its tips |

Prices are in copper (1 gold = 10,000 copper) and times are in UTC. The server opens the data
**read-only**, so it cannot change your data, and it never names your characters.

`my_stock` and `my_item` read what the addon writes at every logout and `/reload`: what each
character holds in its bags, in its bank (as of the last time you opened it) and on the auction
house, its gold, and the addon's own verdict on each item it holds or watches. Mail and the warband
bank are not counted. A character is "character 1", "character 2" and so on, with its auction house:
never its name, and never its class or level (the companion's page shows those two, to you only).
These two tools answer only once the companion has read such a writing; before that they say so.
The companion's own AI gives `my_stock` to its market forecast, and both tools to its recommendation
on one item and to the plan step of its calendar (below); `my_item` never goes to the forecast.

## The one thing it can write

`set_advice` saves one piece of plain-text advice in `fetcher\data\advice.json`: at most 2,000
characters and 4,000 bytes (umlauts and other special letters take two or more bytes each), plus an
optional title. Within these limits the game shows it in full. A new advice replaces the old one,
and `clear_advice` removes it.
You see it:

- on the companion's page under **Advice from your AI** straight away (with a **Clear** button), and
- in the game, in the NyoTrades window's **Companion** tab (German: **Begleiter**) as its own paragraph,
  marked as written by an AI. The companion passes it on within seconds; it appears after a `/reload`. If the
  advice is more than 3 days old, the tab says it may be out of date.

The advice is shown as plain text everywhere. Colour codes, links or other markup in it are shown
as ordinary characters and do nothing.

## Advice for a coming event

Apart from that advice, the AI can leave one piece of advice for a coming event that moves prices
(a raid release, a new phase, a patch): `set_event_advice` saves it in `fetcher\data\event.json`
with the event's day (UTC), within the same limits. `clear_event_advice` removes it. Neither touches
the other advice.

In the game it stands first in the **Companion** tab, under its own heading, with the event's day.
It is shown until 2 days after that day, then the tab leaves it out. The companion's page shows it
too, with its own **Clear** button.

To have your AI work one out, give it the **event brief**:

- In Claude Code and other apps that offer MCP prompts, choose the prompt `event_brief` (in Claude
  Code: `/mcp__nyotrades__event_brief`, add `de` for German).
- Anywhere else, paste the text of `event_brief.en.txt` or `event_brief.de.txt` beside this file.

The AI looks up the announced events itself (on the web) and checks them against your data. It can
read your gold and what you hold with `my_stock` once the addon has written them.

## A recommendation on one item

`set_item_advice` keeps one recommendation on one item at one auction house, in
`fetcher\data\item_ai.json` (at most 100 of them, none older than 30 days; a new one for the same
item and house replaces the old one). It takes the item's `id` and the `house` (both checked against
your data: an unknown item or house is refused with a plain sentence), `text` for the companion's
page (at most 2,000 characters and 4,000 bytes), `short` for the game (one line, at most 300
characters and 600 bytes: what to do and why, not the addon's verdict restated as a label, and no
figure the panel shows: no price, no usual price, no percent against usual, no units a day; a short
form with a price or percent figure is refused, days and units held may stay), `stance` (sell, hold, buy, craft or wait) and, where the stance differs
from the addon's own verdict on the item, `differs`: why. Without it such a recommendation is
refused, and the AI can call again. `clear_item_advice` with `id` and `house` removes one.

How a stance compares with the addon's verdict: the addon's sell and jump advise sell, buy advises
buy, hold advises hold; its craft verdict pays advises craft, while unsold, sell_mats and loses speak
against crafting; fair and lone, or no verdict, advise nothing (nothing is asked then). wait counts as
hold.

You see it on the companion's page, on the item's page (Items view), with its date and the model, and
in the game, after a `/reload`, in the item's side panel of the NyoTrades window: the short form,
headed as an AI recommendation with its date, at the house it is for. After 3 days the panel says it
may be out of date; after 14 days it is no longer shown. The companion's own AI writes these too (the
item page's button **Get recommendation from AI**); it takes the item and house from the button, never
from the model.

## The calendar of the game's events

On the companion's page, the **Calendar** view (German: **Kalender**) has a button **Search for
events**: the companion's own AI then uses its provider's web search (Claude or OpenAI; Gemini later,
an own address has none) to find the game's announced events for the next 8 weeks (raid starts,
phases, patches, seasonal events), with date, certainty and the page each came from. They are kept in
`fetcher\data\calendar.json` (at most 20, past ones left out after 3 days) and shown in date order.

- **What is sent** in this step: the game, the region, the modes and factions of your auction houses
  and the language. Nothing about your gold, your items, your trading or a character.
- **It costs extra**: besides the tokens, the provider bills a small fee for each search. The companion
  asks for at most 8 searches a run (a provider that does not take that limit may run more); how many
  there were is shown with every run. It counts as one run against your monthly cap.
- A search keeps nothing when the AI answered without searching, or found no event it could keep: the
  calendar as it stood stays.
- Everything from the web is cleaned and bounded before it is kept or shown. A source address must be
  http or https with a host name (no IP address, nothing local, no user or password), and the companion
  never opens it. Where the provider reports the addresses it found, an event whose source is not among
  them is dropped; where it reports none, the events are kept and marked as not checked.

**What an event moves.** Where a page the search found says what is wanted around an event (which
goods before it and after it, and why), the event keeps that as `moves` (300 characters, no price) with
the page as its source; the page's host must be one the search reported, else it is left out and the
event stays. The Calendar view shows it under the event ("What it moves: …"), the `calendar` tool gives
it with its source, and the plan step and the forecast build on it. It does not go into the game.

**The plan step.** Where the search kept an event that is no rumour, the same run goes on (no second
run against the cap): the AI reads the stored data with the tools a recommendation on the Items view
has (market data, your gold and stock by character number, your trading; never a character's name; no
web search) and writes, per event that is no rumour, what to buy before it and what to sell before or
after it (at most 600 characters, at most 5 items), shown under the event on the Calendar view. Its plan
for the nearest event becomes the **event advice** in the game, in place of any event advice another AI
left there. A rumour gets no plan. If the plan step fails, the events found stay kept. The search takes
at most 5 minutes, the whole run at most 10.

**By itself.** The Calendar view can set the search to run weekly: once the last search is 7 days old,
the companion starts one after a look, never in the same look as a forecast. Only while the companion
runs; each run costs a search fee.

**In the game.** The Companion tab shows the next 3 events (date, how far off, title, how sure) above
the event advice, as long as the search is no more than 14 days old.

The MCP tool `calendar` lets an AI app of your own read this calendar, with the plans; it cannot write
it. The prompt `event_brief` tells it to look there first.

## What it never touches

The server never opens `credentials.json` (your Battle.net API key), your game's saved settings or
`Data.lua`, and no tool accepts a file path. The only files it writes are `data\advice.json`,
`data\event.json` and `data\item_ai.json` (it reads `data\calendar.json`, never writes it).

## The companion's own AI

You do not need an AI app for the market forecast: the companion can run an AI itself. On its
page, open the **AI** view, pick a provider (Anthropic, OpenAI, Google Gemini, or your own address
for any server that speaks OpenAI's chat completions, such as OpenRouter or a model on your
computer), enter your API key and pick a model. **Run now** writes the forecast: an outlook for the
next 2 to 4 weeks (what is coming from the kept calendar, what it means for goods and why, what to
stock up on and when to sell, gear where the data support it, what fits your gold and stock). A
schedule (daily or weekly; an outlook for weeks seldom needs more than one a week) does it while the
companion runs and new auction data has come in, up to a number of runs a month that you set; a
scheduled run that failed is tried again a day later at the earliest. Every run costs money at your
provider.

- **The key stays on this PC**, in `fetcher\data\ai_key.json`, protected by Windows for your user
  account, apart from every other file. It goes only to the provider you chose, never into a log,
  `Companion.lua` or the page. **Remove key** deletes it here; to cancel it, do that at the provider.
- **What is sent** to the provider: the stored market data, the kept calendar and your trading record
  (purchases, sales, returns) through the same tools as above, read-only; for the forecast and a
  recommendation on one item also your gold and what your characters hold (`my_stock`, and `my_item`
  for an item: characters by number). Never a character's name, never `credentials.json`.
- On an item's page in the **Items** view, **Get recommendation from AI** runs it for that item and
  house; it counts against the same monthly cap.
- On the same page, **Research** (German: **Recherchieren**) has the AI look up what the piece is and who
  looks for such a piece: one request, with the provider's web search where it has one (Claude, OpenAI;
  at most 3 searches), else without ("ohne Netzsuche"). What is sent: the item's name and ID, the game
  and region, and the values the game showed of it and its endings (once the addon read them: after a
  `/reload`); nothing of yours. The note is kept per item in `data\item_research.json` (300 at most),
  without any price; the `item` tool shows it.
- **From the game**: an item of gear without a note has a button **Recherche anfordern** in its side
  panel. The ask (at most 5, kept 14 days, in the game's saved settings) reaches the companion at the
  next `/reload` with the piece's values; the companion then researches it as a run you asked for (the
  monthly cap holds; one AI job per look: the forecast, then the calendar, then research). The game gets
  the notes (`research` in `Companion.lua`: at most 40, 24 KB) and a word on each ask (`research_state`:
  waiting, done, setup, cap, failed, refused); the side panel shows a line above "More" and the two
  sentences under it, never a price.
- **By itself** (AI view: off, 3 or 5 a day): the companion researches gear the game has shown (with its
  values) and that has no note, what you hold or have listed first. A failure ends it for the day; an
  item whose answer was refused is not chosen again for 7 days. Only while the companion runs.
- The forecast becomes the advice (in `data\advice.json`), headed **AI-generated market forecast** on
  the page and in the game. It replaces an advice left by another AI, and an advice set through
  `set_advice` replaces it in turn.

This MCP server stays as it is, for an AI app of your own.

## Register it with Claude Code

In a terminal:

```
claude mcp add --transport stdio nyotrades -- python "C:\Program Files\World of Warcraft\_forever_\Interface\AddOns\NyoTrades\fetcher\mcp_server.py"
```

This uses the default scope, `local`: the server is then only available in Claude Code sessions
started from the folder you ran the command in. To use it in every folder, add `--scope user` after
`add`. Check it with `claude mcp list`. Remove it with `claude mcp remove nyotrades`.

## Register it with Claude Desktop

Open `%APPDATA%\Claude\claude_desktop_config.json` (in Claude Desktop: Settings > Developer >
Edit Config) and add the server under `mcpServers`. Inside JSON every backslash must be doubled:

```json
{
  "mcpServers": {
    "nyotrades": {
      "command": "python",
      "args": ["C:\\Program Files\\World of Warcraft\\_forever_\\Interface\\AddOns\\NyoTrades\\fetcher\\mcp_server.py"]
    }
  }
}
```

If the file already has an `mcpServers` section, add only the `"nyotrades": {...}` entry to it.
Then quit Claude Desktop completely (including from the system tray) and start it again.

If `python` is not found, put the full path of `python.exe` where it says `python`
(in the JSON with doubled backslashes).

## Try it

Ask, for example: "Use NyoTrades: how fresh is my data, what are the best deals on Normal-Alliance,
and leave me advice on what to sell this week."
