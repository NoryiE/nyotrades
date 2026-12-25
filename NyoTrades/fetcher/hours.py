"""The hours of the day an item is best sold and bought at, from its day profile (Store.day_profile):
figures only, no sentences. The hours are those of the computer the companion runs on (its local time).

best_hours(profile) -> None while the profile is too thin to say anything, else
    {"weekday": {"sell": spans, "buy": spans, "unknown": spans}, "weekend": {...}}
spans: [(first hour, last hour)], neighbouring hours as one, over midnight too: (23, 1) is 23:00 to
1:59. sell, buy: [] when no hour stands out, None for a kind of day or a side too thin to say.
"Best" is best among the hours seen: unknown names the hours with too few lists counted to say anything
of (the night, often, when the computer is off), so that it can be said which hours were not seen.

What Companion.lua carries of it (companion.day_hours: the house and the player's items):
house_hours(profile) -> None or {"weekday": {days, gone_days[, sell, posted, unknown]}, "weekend": {...}}
    of a house as a whole (Store.house_profile): when most units went, when most were posted. A rough
    shape only: the house's lists an hour are the most any item has there, and its sums mix lines halved
    at different times (AGE_DAYS), so no count of lists or units is told; and LEAST_GONE and MOST_SHARE,
    made for one item, guard little over thousands. So an hour of the house stands out only when it
    still does without its largest item's units (one big purchase or posting makes no busy hour).
item_finding(profile) -> None or {"weekday": {days, gone_days, looks, gone[, sell, buy, unknown]},
    "weekend": {...}}: what best_hours names of an item and what it stands on; None when it names
    nothing and the item is not close to it either (CLOSE_SHARE).
day_curve(profile) -> None or {"weekday": "s0,…,s23", "weekend": "…", "days": {kind: n}}: of a house as a
    whole, the share of a day's units gone per hour in thousandths (summing to 1000), for the addon to
    weigh a listing's window by; a kind of day too thin left out.
Of both, sell, buy and posted are [] where more than MOST_SPANS separate runs of hours stand out, as
where none does: hours that scattered name no time of day.
The clock of all hours is the one they were counted by, this computer's local time (Store.profile_slot_of:
time.localtime, summer time as Windows keeps it): nothing here converts it. The addon runs on the same
computer, so its date() reads the same clock. Lists counted before a change of summer time sit one hour
off against the clock after it, for as long as they weigh in the profile (it fades: AGE_DAYS); not
converted either.
"""

import math

# All thresholds below are estimates, to be checked once weeks of lists are counted. Where a kind of day
# has a figure of its own (weekday, weekend), both mean about the same number of weeks: a week has 5
# weekdays and 2 weekend days.
# distinct local days the house must have been counted on (for selling: with what went measured): two
# weeks
LEAST_DAYS = 14
# distinct local days the item must have been counted on, of that kind of day: two weeks of each
ITEM_DAYS = {"weekday": 10, "weekend": 4}
# days of that kind units of the item went on: about a week and a half of each; fewer, and what went
# is a few buyers' doing, no pattern of the hours
GONE_DAYS = {"weekday": 7, "weekend": 3}
# units of the item gone over all lists of that kind of day: some 7 a day over the two weeks; with
# fewer, one buyer's purchase alone makes an hour stand out
LEAST_GONE = {"weekday": 100, "weekend": 40}
# no hour may hold more than this share of all units gone of its kind of day: one huge purchase is
# not a busy hour (with it, no hour to sell is named)
MOST_SHARE = 0.4
# lists counted in an hour before it is compared (for selling: lists that could tell what went; for
# buying: lists with a cheapest price); with fewer, one odd list makes the hour
SLOT_LOOKS = 6
# hours of a kind of day that must have enough lists before any is named: half the day, or "best" is
# only best of a few
LEAST_SLOTS = 12
# an hour to sell: so many times the kind of day's mean units gone a list, or more, and no more units
# listed than its mean (supply not high)
SELL_OVER = 1.25
# an hour to buy: its mean cheapest unit price against the item's level (rated: Store.day_profile's
# ratio, each list's cheapest price against the level of its day and time, Store.level_at) at most this
# share of the kind of day's mean, from so many rated lists at least. Not the prices themselves: hours
# counted on other days (the night only since the computer stays on) would stand against a level that
# moved meanwhile, and a falling price would make them cheap. The cheapest price is one listing's: a
# single cheap listing that lies through a few lists moves an hour's mean by a few percent, so 3 % is
# noise; 6 % from 10 lists or more needs the hour to be cheaper on most of them
BUY_UNDER = 0.94
BUY_LOOKS = 10
KINDS_OF_DAY = ("weekday", "weekend")
# an item with nothing named yet whose days of a kind of day reach this share of ITEM_DAYS is close to
# it: Companion.lua carries its progress (an estimate: half way is when "soon" is worth saying)
CLOSE_SHARE = 0.5
# separate runs of hours a side may name in Companion.lua; more are too scattered to be a time of day
# (an estimate: a morning, a noon, an evening and a night). Keeps an item's entry small too.
MOST_SPANS = 4
# hours of a kind of day that must have enough lists (SLOT_LOOKS) before a day curve is made of it; the
# rest are filled in from their neighbours (an estimate: three quarters of the day seen)
CURVE_HOURS = 18


def best_hours(profile):
    """the best hours to sell and to buy of an item's day profile (see above); None when thin"""
    found = {}
    for kind in KINDS_OF_DAY:
        day = profile[kind]
        item_days = profile.get("item_days", {}).get(kind, 0)
        sells = (profile["measured_days"] >= LEAST_DAYS and item_days >= ITEM_DAYS[kind]
                 and profile.get("gone_days", {}).get(kind, 0) >= GONE_DAYS[kind])
        buys = profile["days"] >= LEAST_DAYS and item_days >= ITEM_DAYS[kind]
        found[kind] = {
            "sell": _sell(day, kind) if sells else None,
            "buy": _buy(day) if buys else None,
            "unknown": spans(hour for hour, slot in enumerate(day) if slot["looks"] < SLOT_LOOKS),
        }
    if all(found[kind][side] is None for kind in KINDS_OF_DAY for side in ("sell", "buy")):
        return None
    return found


def _sell(day, kind):
    """the spans of a kind of day with most gone a list and supply not high; None when too few hours
    could tell, too little went, or one hour holds most of it"""
    counted = {
        hour: slot for hour, slot in enumerate(day)
        if slot["measured"] >= SLOT_LOOKS and slot["looks"] >= SLOT_LOOKS
    }
    if len(counted) < LEAST_SLOTS:
        return None
    went = [slot["gone"] * slot["measured"] for slot in day if slot["measured"]]
    total = sum(went)
    if total < LEAST_GONE[kind] or max(went) > MOST_SHARE * total:
        return None
    mean_gone = sum(slot["gone"] for slot in counted.values()) / len(counted)
    mean_listed = sum(slot["listed"] for slot in counted.values()) / len(counted)
    return spans(
        hour for hour, slot in counted.items()
        if slot["gone"] >= SELL_OVER * mean_gone and slot["listed"] <= mean_listed
    )


def _buy(day):
    """the spans of a kind of day whose cheapest price against the level is well under its mean, from
    enough rated lists; None when too few hours have rated ones"""
    counted = {hour: slot for hour, slot in enumerate(day) if slot.get("rated", 0) >= SLOT_LOOKS}
    if len(counted) < LEAST_SLOTS:
        return None
    mean_ratio = sum(slot["ratio"] for slot in counted.values()) / len(counted)
    return spans(
        hour for hour, slot in counted.items()
        if slot["ratio"] <= BUY_UNDER * mean_ratio and slot["rated"] >= BUY_LOOKS
    )


def house_hours(profile):
    """When most units of a house went (sell) and when most were posted (posted), per kind of day, from
    its profile as a whole (Store.house_profile: no prices, so nothing to buy), with the item's care of
    _sell (days, lists an hour, LEAST_SLOTS, LEAST_GONE, MOST_SHARE) and more: an hour stands out only
    when it still has SELL_OVER times the mean a list without its largest item's units (gone_top,
    posted_top). Per kind of day: days, gone_days (the most of any item), the sides named (a side too
    thin to say left out; more than MOST_SPANS runs: []), and unknown (hours with too few lists; only
    where a side is named and it is not empty). None while no side is named."""
    found, any_named = {}, False
    for kind in KINDS_OF_DAY:
        entry = {"days": int(profile.get("item_days", {}).get(kind, 0)), "gone_days": int(profile.get("gone_days", {}).get(kind, 0))}
        for side, field in (("sell", "gone"), ("posted", "posted")):
            named = _house_side(profile, kind, field)
            if named is not None:
                entry[side] = named
        if "sell" in entry or "posted" in entry:
            any_named = True
            unknown = spans(hour for hour, slot in enumerate(profile[kind]) if slot["looks"] < SLOT_LOOKS)
            if unknown:
                entry["unknown"] = unknown
        found[kind] = entry
    return found if any_named else None


def day_curve(profile):
    """A house's share of a day's sales per hour, for the addon to weigh a listing's window by
    (Store.house_profile): {"weekday": "s0,…,s23", "weekend": "…", "days": {kind: days}}, each share in
    thousandths, the 24 summing to 1000 exactly; a kind of day too thin left out (_curve), None when both
    are."""
    found, days = {}, {}
    for kind in KINDS_OF_DAY:
        shares = _curve(profile, kind)
        if shares is not None:
            found[kind] = ",".join(map(str, shares))
            days[kind] = int(profile.get("item_days", {}).get(kind, 0))
    return dict(found, days=days) if found else None


def _curve(profile, kind):
    """the 24 shares in thousandths of a kind of day, or None when too thin: the house's days as for its
    hours to sell (LEAST_DAYS, ITEM_DAYS, GONE_DAYS, LEAST_GONE), CURVE_HOURS hours with SLOT_LOOKS lists
    that could tell what went. An hour's figure is the units gone a list without its largest item's (one
    big purchase is no busy hour); an hour without enough lists is filled in between the nearest counted
    on either side, round the circle; then smoothed once (1-2-1, round the circle too)."""
    if (profile["measured_days"] < LEAST_DAYS or profile.get("item_days", {}).get(kind, 0) < ITEM_DAYS[kind]
            or profile.get("gone_days", {}).get(kind, 0) < GONE_DAYS[kind]):
        return None
    day = profile[kind]
    if sum(slot["gone"] * slot["measured"] for slot in day if slot["measured"]) < LEAST_GONE[kind]:
        return None
    rates = {
        hour: max(0.0, slot["gone"] - (slot.get("gone_top") or 0)) for hour, slot in enumerate(day)
        if slot["measured"] >= SLOT_LOOKS and slot["looks"] >= SLOT_LOOKS
    }
    if len(rates) < CURVE_HOURS:
        return None
    filled = []
    for hour in range(24):
        if hour in rates:
            filled.append(rates[hour])
            continue
        back = next(step for step in range(1, 24) if (hour - step) % 24 in rates)
        ahead = next(step for step in range(1, 24) if (hour + step) % 24 in rates)
        filled.append((rates[(hour - back) % 24] * ahead + rates[(hour + ahead) % 24] * back) / (back + ahead))
    smooth = [(filled[hour - 1] + 2 * filled[hour] + filled[(hour + 1) % 24]) / 4 for hour in range(24)]
    total = sum(smooth)
    if total <= 0:
        return None
    # (whole thousandths summing to 1000: each rounded down, the rest to the largest remainders, the
    # earlier hour first among equal ones)
    exact = [value * 1000 / total for value in smooth]
    shares = [math.floor(value) for value in exact]
    for hour in sorted(range(24), key=lambda hour: (shares[hour] - exact[hour], hour))[:1000 - sum(shares)]:
        shares[hour] += 1
    return shares


def _house_side(profile, kind, field):
    """the spans of a kind of day of a house with most units gone (field "gone": and no more listed than
    the mean) or posted ("posted") a list, each hour so even without its largest item; None when too
    thin to say (as _sell)"""
    if (profile["measured_days"] < LEAST_DAYS or profile.get("item_days", {}).get(kind, 0) < ITEM_DAYS[kind]
            or profile.get("gone_days", {}).get(kind, 0) < GONE_DAYS[kind]):
        return None
    day = profile[kind]
    counted = {
        hour: slot for hour, slot in enumerate(day)
        if slot["measured"] >= SLOT_LOOKS and slot["looks"] >= SLOT_LOOKS
    }
    if len(counted) < LEAST_SLOTS:
        return None
    went = [slot[field] * slot["measured"] for slot in day if slot["measured"]]
    total = sum(went)
    if total < LEAST_GONE[kind] or max(went) > MOST_SHARE * total:
        return None
    mean = sum(slot[field] for slot in counted.values()) / len(counted)
    mean_listed = sum(slot["listed"] for slot in counted.values()) / len(counted)
    return scattered(spans(
        hour for hour, slot in counted.items()
        if slot[field] - slot.get(field + "_top", 0) >= SELL_OVER * mean
        and (field != "gone" or slot["listed"] <= mean_listed)
    ))


def scattered(runs):
    """spans as Companion.lua carries a side: [] when more than MOST_SPANS runs stand out (no time of
    day), else as they are"""
    return [] if len(runs) > MOST_SPANS else runs


def basis(profile, kind):
    """what a finding of a kind of day stands on: the item's days and days units went (as the profile
    has them, halved with its line), lists counted over its hours, units gone over them (whole)"""
    day = profile[kind]
    return {
        "days": int(profile.get("item_days", {}).get(kind, 0)),
        "gone_days": int(profile.get("gone_days", {}).get(kind, 0)),
        "looks": sum(slot["looks"] for slot in day),
        "gone": round(sum(slot["gone"] * slot["measured"] for slot in day if slot["measured"])),
    }


def item_finding(profile):
    """What Companion.lua carries of an item's day profile: per kind of day its basis, and sell, buy
    (spans; [] when no hour stands out, or more than MOST_SPANS runs do: scattered) and unknown (only
    where not empty) as best_hours names them; a
    side best_hours cannot say of (None) is left out. None when best_hours names nothing and no kind of
    day has CLOSE_SHARE of ITEM_DAYS yet: no "nothing yet" for every item."""
    found = best_hours(profile)
    close = any(profile.get("item_days", {}).get(kind, 0) >= CLOSE_SHARE * ITEM_DAYS[kind] for kind in KINDS_OF_DAY)
    if found is None and not close:
        return None
    result = {}
    for kind in KINDS_OF_DAY:
        entry = basis(profile, kind)
        named = found and {side: scattered(found[kind][side]) for side in ("sell", "buy") if found[kind][side] is not None}
        if named:
            entry.update(named)
            if found[kind]["unknown"]:
                entry["unknown"] = found[kind]["unknown"]
        result[kind] = entry
    return result


def named(finding):
    """whether an item_finding names hours (to sell or to buy, [] too: "no hour stands out" is a finding)"""
    return bool(finding) and any("sell" in finding[kind] or "buy" in finding[kind] for kind in KINDS_OF_DAY)


def spans(hours):
    """hours of the day (0-23) as [(first, last)], neighbours joined, over midnight too (23 and 0:
    one span (23, 0)); all 24 are (0, 23)"""
    hours = sorted(set(hours))
    if len(hours) == 24:
        return [(0, 23)]
    runs = []
    for hour in hours:
        if runs and hour == runs[-1][1] + 1:
            runs[-1][1] = hour
        else:
            runs.append([hour, hour])
    if len(runs) > 1 and runs[0][0] == 0 and runs[-1][1] == 23:
        runs[-1][1] = runs.pop(0)[1]
    return [tuple(run) for run in runs]
