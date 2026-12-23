import '../models/birth_input.dart';
import 'ganzhi_date_finder.dart';

/// A calendar date read out of free text. [hour] is null when the text gave
/// no time, so the form can ask rather than silently assume noon.
class ParsedDate {
  final CalendarType calendar;
  final int year;
  final int month;
  final int day;
  final bool isLeapMonth;
  final int? hour;
  final int minute;

  const ParsedDate({
    required this.calendar,
    required this.year,
    required this.month,
    required this.day,
    this.isLeapMonth = false,
    this.hour,
    this.minute = 0,
  });
}

/// What a pasted line said about a birth: 四柱, or a date, plus the gender
/// when it was stated.
class ParsedBirth {
  final Gender? gender;

  /// 年月日时, when four consistent pillars were found.
  final List<String>? pillars;
  final ParsedDate? date;

  const ParsedBirth({this.gender, this.pillars, this.date});

  bool get isEmpty => pillars == null && date == null;
}

/// Reads 「坤造 癸丑 丁巳 癸丑 辛酉」 or 「1973年5月17日 18:14 男」, the two
/// ways a birth is actually written down, so it can be pasted instead of
/// picked out of eight dropdowns.
class BirthTextParser {
  BirthTextParser._();

  static const _gan = GanZhiDateFinder.kGan;
  static const _zhi = GanZhiDateFinder.kZhi;

  /// Whatever may sit between two characters of a 八字: space, punctuation,
  /// and the 年月日时柱 labels people write after each pillar.
  static const _sep = r'[\s,，、.。·|/:：;；年月日时時柱干支天地]*';

  static ParsedBirth parse(String text) {
    final pillars = _pillarsOf(text);
    return ParsedBirth(
      gender: _genderOf(text),
      pillars: pillars,
      date: pillars == null ? _dateOf(text) : null,
    );
  }

  /// Null when the text says neither, or both — a wrong gender reverses the
  /// 大运, so a guess is worse than asking.
  static Gender? _genderOf(String text) {
    final qian = text.contains('乾造'), kun = text.contains('坤造');
    if (qian != kun) return qian ? Gender.male : Gender.female;
    final male = text.contains('男'), female = text.contains('女');
    if (male != female) return male ? Gender.male : Gender.female;
    return null;
  }

  static List<String>? _pillarsOf(String text) {
    // 癸丑 丁巳 癸丑 辛酉 — tried from every position, because a pasted post
    // may list 大运 or mention a 流年 before the 八字 itself.
    final inline = RegExp('([$_gan])([$_zhi])$_sep([$_gan])([$_zhi])$_sep'
        '([$_gan])([$_zhi])$_sep([$_gan])([$_zhi])');
    for (var i = 0; i < text.length; i++) {
      final m = inline.matchAsPrefix(text, i);
      if (m == null) continue;
      final p = [for (var k = 1; k < 8; k += 2) '${m[k]}${m[k + 1]}'];
      if (_consistent(p)) return p;
    }

    // 癸 丁 癸 辛 / 丑 巳 丑 酉 — stems on one line, branches on the next.
    final rows = RegExp('([$_gan])$_sep([$_gan])$_sep([$_gan])$_sep([$_gan])'
        '$_sep([$_zhi])$_sep([$_zhi])$_sep([$_zhi])$_sep([$_zhi])');
    for (final m in rows.allMatches(text)) {
      final p = [for (var k = 1; k <= 4; k++) '${m[k]}${m[k + 4]}'];
      if (_consistent(p)) return p;
    }
    return null;
  }

  /// 五虎遁 and 五鼠遁: the year stem fixes the month stems and the day stem
  /// fixes the hour stems. A run of 大运 or a typo almost never passes.
  static bool _consistent(List<String> p) {
    final sixty = GanZhiDateFinder.sixtyJiaZi();
    return sixty.contains(p[0]) &&
        sixty.contains(p[2]) &&
        GanZhiDateFinder.monthPillarsFor(p[0][0]).contains(p[1]) &&
        GanZhiDateFinder.hourPillarsFor(p[2][0]).contains(p[3]);
  }

  static final _date = RegExp(
      r'((?:19|20)\d{2})\s*[年\-/.]\s*(闰)?\s*(\d{1,2})\s*[月\-/.]\s*(\d{1,2})(?!\d)');
  static final _time = RegExp(
      r'(凌晨|早上|上午|中午|下午|傍晚|晚上)?\s*(\d{1,2})\s*(?:[:：]|点|时|時)\s*(\d{1,2})?(半)?');

  static ParsedDate? _dateOf(String text) {
    final m = _date.firstMatch(text);
    if (m == null) return null;
    final year = int.parse(m[1]!);
    final month = int.parse(m[3]!);
    final day = int.parse(m[4]!);
    if (year < 1900 || year > 2049) return null;
    if (month < 1 || month > 12 || day < 1) return null;

    final lunar = RegExp('农历|阴历|農曆|旧历').hasMatch(text);
    // 「2月30日」 is a typo in 公历 and must not roll over into March.
    final maxDay = lunar ? 30 : DateTime(year, month + 1, 0).day;
    if (day > maxDay) return null;

    int? hour;
    var minute = 0;
    final t = _time.firstMatch(text.substring(m.end));
    if (t != null) {
      var h = int.parse(t[2]!);
      final mi = t[4] != null ? 30 : int.tryParse(t[3] ?? '') ?? 0;
      final afternoon = const {'下午', '傍晚', '晚上'}.contains(t[1]);
      if ((afternoon || (t[1] == '中午' && h < 3)) && h < 12) h += 12;
      if (h < 24 && mi < 60) {
        hour = h;
        minute = mi;
      }
    }
    return ParsedDate(
      calendar: lunar ? CalendarType.lunar : CalendarType.solar,
      year: year,
      month: month,
      day: day,
      isLeapMonth: lunar && m[2] != null,
      hour: hour,
      minute: minute,
    );
  }
}
