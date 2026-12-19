"""The daily times. Every `now` is an aware datetime in an explicit zone, so nothing here
depends on the zone of the machine running the tests."""
import datetime
import os
import unittest
from unittest import mock
from zoneinfo import ZoneInfo

from news import schedule

AMS = ZoneInfo("Europe/Amsterdam")
SLOTS = ["06:30", "17:30"]


def at(year, month, day, hour, minute, fold=0):
    return datetime.datetime(year, month, day, hour, minute, tzinfo=AMS, fold=fold)


def run_day(slots, start, hours, done=None):
    """Call `due` every 30 seconds for `hours` from `start` (a UTC instant), marking done at
    once each slot it gives, as a job that succeeds would: the slots given, in order."""
    done = set(done or ())
    given = []
    utc = start.astimezone(datetime.timezone.utc)
    for step in range(hours * 120):
        now = (utc + datetime.timedelta(seconds=30 * step)).astimezone(AMS)
        slot = schedule.due(now, slots, done)
        if slot is not None:
            given.append((slot, now))
            done.add(slot[0])
    return given


class DueTest(unittest.TestCase):
    def test_before_the_first_slot_with_last_evening_done(self):
        self.assertIsNone(schedule.due(at(2026, 12, 15, 6, 29), SLOTS, {"2026-12-14 17:30"}))

    def test_at_the_slot(self):
        self.assertEqual(schedule.due(at(2026, 12, 15, 6, 30), SLOTS, {"2026-12-14 17:30"}),
                         ("2026-12-15 06:30", "morning"))

    def test_later_in_the_morning_with_nothing_done(self):
        self.assertEqual(schedule.due(at(2026, 12, 15, 9, 0), SLOTS, set()),
                         ("2026-12-15 06:30", "morning"))

    def test_only_the_most_recent_slot(self):
        # the morning is not done either, and is less than 24 hours old: never offered now
        self.assertEqual(schedule.due(at(2026, 12, 15, 20, 0), SLOTS, set()),
                         ("2026-12-15 17:30", "evening"))

    def test_an_older_slot_is_not_offered_once_the_newer_is_done(self):
        self.assertIsNone(schedule.due(at(2026, 12, 15, 18, 0), SLOTS, {"2026-12-15 17:30"}))

    def test_evening_done(self):
        self.assertIsNone(schedule.due(at(2026, 12, 15, 23, 0), SLOTS, {"2026-12-15 17:30"}))

    def test_after_two_days_off(self):
        self.assertEqual(schedule.due(at(2026, 12, 15, 19, 0), SLOTS, {"2026-12-12 17:30"}),
                         ("2026-12-15 17:30", "evening"))

    def test_last_evening_within_twelve_hours(self):
        self.assertEqual(schedule.due(at(2026, 12, 15, 5, 0), SLOTS, set()),
                         ("2026-12-14 17:30", "evening"))

    def test_last_evening_too_old(self):
        self.assertIsNone(schedule.due(at(2026, 12, 15, 6, 0), SLOTS, set()))

    def test_twelve_hours_exactly_is_still_offered(self):
        self.assertEqual(schedule.due(at(2026, 12, 15, 5, 30), SLOTS, set()),
                         ("2026-12-14 17:30", "evening"))
        self.assertIsNone(schedule.due(at(2026, 12, 15, 5, 31), SLOTS, set()))

    def test_noon_is_evening(self):
        self.assertEqual(schedule.due(at(2026, 12, 15, 12, 0), ["11:59", "12:00"], set()),
                         ("2026-12-15 12:00", "evening"))
        self.assertEqual(schedule.due(at(2026, 12, 15, 11, 59), ["11:59", "12:00"], set()),
                         ("2026-12-15 11:59", "morning"))

    def test_no_slots(self):
        self.assertIsNone(schedule.due(at(2026, 12, 15, 9, 0), [], set()))

    def test_the_same_time_twice_is_one_slot(self):
        given = run_day(["06:30", "06:30"], at(2026, 12, 15, 0, 0), 24)
        self.assertEqual([slot for slot, _ in given], [("2026-12-15 06:30", "morning")])

    def test_unsorted_slots(self):
        self.assertEqual(schedule.due(at(2026, 12, 15, 20, 0), ["17:30", "06:30"], set()),
                         ("2026-12-15 17:30", "evening"))

    def test_an_ordinary_day_gives_each_slot_once(self):
        given = run_day(SLOTS, at(2026, 12, 15, 0, 0), 24, {"2026-12-14 17:30"})
        self.assertEqual([slot for slot, _ in given],
                         [("2026-12-15 06:30", "morning"), ("2026-12-15 17:30", "evening")])
        self.assertEqual([now for _, now in given],
                         [at(2026, 12, 15, 6, 30), at(2026, 12, 15, 17, 30)])

    def test_slot_in_the_hour_skipped_in_spring(self):
        # 2027-03-28: the clocks go from 02:00 to 03:00; 02:30 does not exist that day.
        # The slot comes once, an hour of real time after 01:30, at 03:30 summer time.
        given = run_day(["02:30"], at(2027, 3, 27, 12, 0), 36, {"2027-03-27 02:30"})
        self.assertEqual([slot for slot, _ in given], [("2027-03-28 02:30", "morning")])
        self.assertEqual(given[0][1].utcoffset(), datetime.timedelta(hours=2))
        self.assertEqual((given[0][1].hour, given[0][1].minute), (3, 30))

    def test_slot_in_the_hour_repeated_in_autumn(self):
        # 2027-10-31: the clocks go from 03:00 back to 02:00; 02:30 happens twice. The slot
        # comes once, at the first 02:30 (summer time); at the second it is done.
        given = run_day(["02:30"], at(2027, 10, 30, 12, 0), 36, {"2027-10-30 02:30"})
        self.assertEqual([slot for slot, _ in given], [("2027-10-31 02:30", "morning")])
        self.assertEqual(given[0][1].utcoffset(), datetime.timedelta(hours=2))

    def test_repeated_hour_not_yet_done_at_the_second_time(self):
        # A job for the first 02:30 still running at the second: the same key, not a new one
        first = at(2027, 10, 31, 2, 30)
        second = at(2027, 10, 31, 2, 30, fold=1)
        self.assertEqual(schedule.due(first, ["02:30"], set()), ("2027-10-31 02:30", "morning"))
        self.assertEqual(schedule.due(second, ["02:30"], set()), ("2027-10-31 02:30", "morning"))
        self.assertIsNone(schedule.due(second, ["02:30"], {"2027-10-31 02:30"}))

    def test_daylight_saving_days_with_the_real_slots(self):
        for start in (at(2027, 3, 27, 18, 0), at(2027, 10, 30, 18, 0)):
            day = start.date() + datetime.timedelta(days=1)
            given = run_day(SLOTS, start, 26, {start.strftime("%Y-%m-%d") + " 17:30"})
            self.assertEqual([slot for slot, _ in given],
                             [(day.isoformat() + " 06:30", "morning"),
                              (day.isoformat() + " 17:30", "evening")])

    def test_twelve_hours_are_real_hours_across_the_change(self):
        # 17:30 summer time on 2027-10-30, then the clocks go back: 12 real hours later the
        # wall clock says 04:30, not 05:30
        self.assertEqual(schedule.due(at(2027, 10, 31, 4, 30), ["17:30"], set()),
                         ("2027-10-30 17:30", "evening"))
        self.assertIsNone(schedule.due(at(2027, 10, 31, 4, 31), ["17:30"], set()))


class LocalZoneTest(unittest.TestCase):
    def test_tz_variable(self):
        with mock.patch.dict(os.environ, {"TZ": "Asia/Tokyo"}):
            zone = schedule.local_zone()
        now = datetime.datetime(2026, 7, 1, 12, 0, tzinfo=zone)
        self.assertEqual(now.utcoffset(), datetime.timedelta(hours=9))

    def test_tz_variable_with_a_colon(self):
        with mock.patch.dict(os.environ, {"TZ": ":Europe/Amsterdam"}):
            zone = schedule.local_zone()
        self.assertEqual(datetime.datetime(2026, 7, 1, tzinfo=zone).utcoffset(),
                         datetime.timedelta(hours=2))
        self.assertEqual(datetime.datetime(2026, 12, 1, tzinfo=zone).utcoffset(),
                         datetime.timedelta(hours=1))

    def test_always_a_zone(self):
        with mock.patch.dict(os.environ, {"TZ": "Not/A_Zone"}):
            zone = schedule.local_zone()
        self.assertIsInstance(zone, datetime.tzinfo)


if __name__ == "__main__":
    unittest.main()
