/// Offline China A-share trading-day calendar.
///
/// Exchange rules define trading days as Monday through Friday, excluding
/// national statutory holidays and exchange-announced closures. Official
/// closure dates are bundled for published calendar years. Unpublished years
/// fall back to weekdays so long-range cash forecasts remain usable.
class ChinaTradingCalendar {
  const ChinaTradingCalendar();

  static const officialScheduleYears = {2025, 2026};

  bool hasOfficialScheduleFor(int year) => officialScheduleYears.contains(year);

  bool isTradingDay(DateTime value) {
    final date = DateTime.utc(value.year, value.month, value.day);
    if (date.weekday == DateTime.saturday || date.weekday == DateTime.sunday) {
      return false;
    }
    return !_officialClosures.contains(_dateKey(date));
  }
}

// Sources:
// https://www.sse.com.cn/disclosure/dealinstruc/closed/
// https://www.sse.com.cn/lawandrules/sselawsrules2025/stocks/exchange/
const _officialClosures = <int>{
  // 2025 exchange closures that fall on weekdays.
  20250101,
  20250128,
  20250129,
  20250130,
  20250131,
  20250203,
  20250204,
  20250404,
  20250501,
  20250502,
  20250505,
  20250602,
  20251001,
  20251002,
  20251003,
  20251006,
  20251007,
  20251008,

  // 2026 exchange closures that fall on weekdays.
  20260101,
  20260102,
  20260216,
  20260217,
  20260218,
  20260219,
  20260220,
  20260223,
  20260406,
  20260501,
  20260504,
  20260505,
  20260619,
  20260925,
  20261001,
  20261002,
  20261005,
  20261006,
  20261007,
};

int _dateKey(DateTime date) => date.year * 10000 + date.month * 100 + date.day;
