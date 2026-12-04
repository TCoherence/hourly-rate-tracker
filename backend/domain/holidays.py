"""Local work-calendar rules and a reproducible US federal holiday preset.

Federal dates are the weekday observations under the modern Monday-Friday
schedule. Company policies differ; individual dates may always be overridden.
The modern federal schedule is defined here from 1971 onward.
"""
from __future__ import annotations

from datetime import date, timedelta
from functools import lru_cache

CALENDARS = frozenset(('none', 'us_federal'))
OVERRIDE_KINDS = frozenset(('paid_holiday', 'workday'))
MAX_OVERRIDES = 20000


def validate_holiday_calendar(value):
    if not isinstance(value, str) or value not in CALENDARS:
        raise ValueError('请选择有效的工作日历')
    return value


def validate_holiday_overrides(value):
    if not isinstance(value, list) or len(value) > MAX_OVERRIDES:
        raise ValueError('无效的工作日历调整')
    result, seen = [], set()
    for entry in value:
        if not isinstance(entry, dict) or set(entry) != {'date', 'kind'}:
            raise ValueError('无效的工作日历调整')
        text = entry['date']
        if not isinstance(text, str) or len(text) != 10:
            raise ValueError('工作日历日期须为 YYYY-MM-DD')
        try:
            day = date.fromisoformat(text)
        except ValueError:
            raise ValueError('无效的工作日历日期') from None
        if (day.isoformat() != text or text in seen or not isinstance(entry['kind'], str)
                or entry['kind'] not in OVERRIDE_KINDS):
            raise ValueError('无效或重复的工作日历调整')
        seen.add(text)
        result.append({'date': text, 'kind': entry['kind']})
    return sorted(result, key=lambda entry: entry['date'])


def _nth_weekday(year, month, weekday, number):
    first = date(year, month, 1)
    return first + timedelta(days=(weekday - first.weekday()) % 7 + 7 * (number - 1))


def _last_weekday(year, month, weekday):
    # All months used here have 31 days.
    last = date(year, month, 31)
    return last - timedelta(days=(last.weekday() - weekday) % 7)


def _observed(day):
    if day.weekday() == 5:
        return day - timedelta(days=1)
    if day.weekday() == 6:
        return day + timedelta(days=1)
    return day


@lru_cache(maxsize=512)
def _us_federal_dates(year):
    """Return immutable (date, id) pairs whose observed date falls in year."""
    if not 1 <= year <= 9999:
        raise ValueError('无效的日历年份')
    if year < 1971:
        return ()
    dates = {}
    # New Year's observance can fall on December 31 of the preceding year.
    for anchor in range(max(1971, year - 1), min(9999, year + 1) + 1):
        fixed = [(1, 1, 'new_years_day'), (7, 4, 'independence_day'),
                 (11, 11, 'veterans_day'), (12, 25, 'christmas_day')]
        if anchor >= 2021:
            fixed.append((6, 19, 'juneteenth'))
        for month, day, ident in fixed:
            # From 1971 through 1977 Veterans Day was the fourth Monday in October.
            if ident == 'veterans_day' and anchor <= 1977:
                observed = _nth_weekday(anchor, 10, 0, 4)
            else:
                try:
                    observed = _observed(date(anchor, month, day))
                except OverflowError:
                    continue
            if observed.year == year:
                dates[observed] = ident
    dates[_nth_weekday(year, 2, 0, 3)] = 'washingtons_birthday'
    dates[_last_weekday(year, 5, 0)] = 'memorial_day'
    dates[_nth_weekday(year, 9, 0, 1)] = 'labor_day'
    dates[_nth_weekday(year, 10, 0, 2)] = 'columbus_day'
    dates[_nth_weekday(year, 11, 3, 4)] = 'thanksgiving'
    if year >= 1986:
        dates[_nth_weekday(year, 1, 0, 3)] = 'martin_luther_king_jr_day'
    return tuple(sorted(dates.items()))


def preset_holidays(year, calendar):
    """Return observed holiday dates and stable IDs for one calendar year."""
    validate_holiday_calendar(calendar)
    if type(year) is not int or not 1 <= year <= 9999:
        raise ValueError('无效的日历年份')
    return dict(_us_federal_dates(year)) if calendar == 'us_federal' else {}


def holiday_month(month, calendar):
    """Describe one preset month without reading or saving user settings."""
    validate_holiday_calendar(calendar)
    if (not isinstance(month, str) or len(month) != 7 or month[4] != '-'
            or not (month[:4] + month[5:]).isascii()
            or not (month[:4] + month[5:]).isdigit()):
        raise ValueError('请选择有效的日历月份')
    try:
        first = date(int(month[:4]), int(month[5:]), 1)
    except ValueError:
        raise ValueError('请选择有效的日历月份') from None
    holidays = [{'date': day.isoformat(), 'id': ident}
                for day, ident in preset_holidays(first.year, calendar).items()
                if day.month == first.month]
    return {'month': month, 'calendar': calendar, 'holidays': holidays}


def day_kind(day, settings):
    """Return workday, paid_holiday, or off for a local calendar date."""
    if not isinstance(day, date):
        raise ValueError('无效的工作日历日期')
    text = day.isoformat()
    override_map = settings.get('_holiday_override_map')
    if override_map is None:
        override_map = {entry['date']: entry['kind'] for entry in settings.get('holiday_overrides', [])}
    if text in override_map:
        return override_map[text]
    workdays = settings.get('workdays', [0, 1, 2, 3, 4])
    if day.weekday() not in workdays:
        return 'off'
    calendar = settings.get('holiday_calendar', 'none')
    if day in preset_holidays(day.year, calendar):
        return 'paid_holiday'
    return 'workday'
