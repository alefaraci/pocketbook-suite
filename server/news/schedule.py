"""The daily times: which scheduled edition is due now.

A slot is a time of day, "HH:MM", in the zone of `now`, which must be an aware datetime
whose zone knows its daylight-saving rules (a zoneinfo.ZoneInfo: `local_zone` gives the
server's). A slot of a given day is named "YYYY-MM-DD HH:MM", by that day's date and the time
as written, whatever the clocks did that day: so a day has one slot of each time, never none
and never two.

- A time the clocks skip that day (02:30 when they go from 02:00 to 03:00) is the moment
  it would be had they not moved yet: an hour of real time after 01:30, which the clocks
  show as 03:30.
- A time the clocks show twice (02:30 when they go back from 03:00 to 02:00) is the first
  of the two; at the second, it has the same name, already done or already being made.

Times are compared, and their age counted, as instants (`timestamp`), never as wall clock
times: Python compares two datetimes of the same zone by their wall clock, which is wrong
across a change of the clocks.
"""
import datetime
import os
import zoneinfo

WINDOW = 12 * 3600  # seconds: an older slot is not made any more
NOON = 12


def _time(slot):
    hour, minute = slot.split(":")
    return datetime.time(int(hour), int(minute))


def due(now, slots, done):
    """(slot key, kind) of the most recent slot not after `now`, if it is at most WINDOW
    old and not in `done`; else None. Only the most recent slot counts: once it is done, or
    being made, an older one is never offered, so editions never come out of order. `kind`
    is "morning" for a time before noon, else "evening". `slots` may be empty or hold the
    same time twice."""
    times = sorted({_time(slot) for slot in slots})
    if not times:
        return None
    zone = now.tzinfo
    instant = now.timestamp()
    today = now.date()
    latest = None  # (instant, key, kind)
    for day in (today - datetime.timedelta(days=1), today):
        for at in times:
            moment = datetime.datetime.combine(day, at, tzinfo=zone).timestamp()  # fold=0
            if moment <= instant and (latest is None or moment > latest[0]):
                key = "%s %02d:%02d" % (day.isoformat(), at.hour, at.minute)
                latest = (moment, key, "morning" if at.hour < NOON else "evening")
    if latest is None or instant - latest[0] > WINDOW or latest[1] in done:
        return None
    return latest[1], latest[2]


def local_zone():
    """The server's zone, with its rules: from TZ when it names a zone, else from
    /etc/localtime. Failing both, the current offset, without rules (a change of the clocks
    is then an hour off until the service is restarted)."""
    name = os.environ.get("TZ", "").lstrip(":")
    if name:
        try:
            return zoneinfo.ZoneInfo(name)
        except (ValueError, zoneinfo.ZoneInfoNotFoundError):
            pass
    try:
        with open("/etc/localtime", "rb") as f:
            return zoneinfo.ZoneInfo.from_file(f, key="localtime")
    except (OSError, ValueError):
        return datetime.datetime.now().astimezone().tzinfo
