import 'package:flutter_test/flutter_test.dart';

import 'package:bazi_app/core/engine/birth_text_parser.dart';
import 'package:bazi_app/core/models/birth_input.dart';

void main() {
  const bazi = ['癸丑', '丁巳', '癸丑', '辛酉'];

  group('四柱', () {
    for (final (name, text) in const [
      ('spaced', '癸丑 丁巳 癸丑 辛酉'),
      ('run together', '癸丑丁巳癸丑辛酉'),
      ('labelled', '癸丑年 丁巳月 癸丑日 辛酉时'),
      ('punctuated', '八字：癸丑、丁巳、癸丑、辛酉。'),
      ('stems over branches', '乾造：癸 丁 癸 辛\n　　　丑 巳 丑 酉'),
      ('after a 大运 list', '大运 丙辰 乙卯 甲寅 癸丑\n命造 癸丑 丁巳 癸丑 辛酉'),
      ('before a question', '癸丑 丁巳 癸丑 辛酉\nA 己丑年破财\nB 己丑年发财'),
    ]) {
      test(name, () => expect(BirthTextParser.parse(text).pillars, bazi));
    }

    test('an impossible combination is not a 八字', () {
      // 癸年 has no 甲巳 month, and 甲丑 is not one of the sixty.
      expect(BirthTextParser.parse('癸丑 甲巳 癸丑 辛酉').isEmpty, isTrue);
      expect(BirthTextParser.parse('甲辰年破财').isEmpty, isTrue);
    });
  });

  test('gender is read when stated and never guessed', () {
    Gender? g(String t) => BirthTextParser.parse(t).gender;
    expect(g('乾造 癸丑'), Gender.male);
    expect(g('坤造'), Gender.female);
    expect(g('女命'), Gender.female);
    expect(g('癸丑 丁巳'), isNull);
    expect(g('男女皆可'), isNull);
    // 坤造 outranks the 男 in a question about her husband.
    expect(g('坤造，今年遇到的男友如何'), Gender.female);
  });

  group('日期', () {
    test('公历 with a time', () {
      final d = BirthTextParser.parse('1973年5月17日 18:14 男').date!;
      expect((d.year, d.month, d.day, d.hour, d.minute), (1973, 5, 17, 18, 14));
      expect(d.calendar, CalendarType.solar);
    });

    test('spoken times', () {
      ParsedDate d(String t) => BirthTextParser.parse(t).date!;
      expect(d('1990-1-5 下午3点半').hour, 15);
      expect(d('1990-1-5 下午3点半').minute, 30);
      expect(d('1990/1/5 早上8时').hour, 8);
      expect(d('1990.1.5 中午12点').hour, 12);
    });

    test('a missing time stays missing', () {
      expect(BirthTextParser.parse('1990年1月5日').date!.hour, isNull);
    });

    test('农历 and 闰月', () {
      final d = BirthTextParser.parse('农历1990年闰5月3日').date!;
      expect(d.calendar, CalendarType.lunar);
      expect(d.isLeapMonth, isTrue);
    });

    test('impossible dates are refused, not rolled over', () {
      expect(BirthTextParser.parse('1990年2月30日').isEmpty, isTrue);
      expect(BirthTextParser.parse('1990年13月3日').isEmpty, isTrue);
    });
  });
}
