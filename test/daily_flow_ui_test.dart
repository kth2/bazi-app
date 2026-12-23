import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bazi_app/core/analysis/bazi_analysis_service.dart';
import 'package:bazi_app/core/analysis/example_repository.dart';
import 'package:bazi_app/core/cases/case_record.dart';
import 'package:bazi_app/core/storage/recent_charts.dart';
import 'package:bazi_app/features/ai/ai_analysis_page.dart';
import 'package:bazi_app/features/cases/case_detail_page.dart';
import 'package:bazi_app/features/cases/case_list_page.dart';
import 'package:bazi_app/features/chart/chart_page.dart';
import 'package:bazi_app/features/input/input_page.dart';
import 'package:bazi_app/providers/ai_provider.dart';
import 'package:bazi_app/providers/analysis_provider.dart';
import 'package:bazi_app/providers/birth_input_provider.dart';
import 'package:bazi_app/providers/case_provider.dart';
import 'package:bazi_app/services/ai_service.dart';

import 'support/memory_case_store.dart';

/// Answers questions; fails the four-part analysis, as a spent quota does.
class _Ai extends AiService {
  int analyses = 0;

  @override
  Future<String> complete(String prompt, AiSettings settings,
      {double? temperature}) async {
    if (prompt.contains('【用户问题】')) return '答案：B\n理由……';
    analyses++;
    throw const AiException('Gemini 请求失败 (429)：额度已用完');
  }
}

void main() {
  late MemoryCaseStore store;
  late _Ai ai;

  setUp(() {
    SharedPreferences.setMockInitialValues({'ai_key_gemini': 'k'});
    store = MemoryCaseStore();
    ai = _Ai();
  });

  Future<void> show(WidgetTester tester, Widget page,
      {double width = 360, bool chart = true}) async {
    tester.view.physicalSize = Size(width * 3, 2600 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        if (chart) birthInputProvider.overrideWith((ref) => kTestInput),
        caseRepositoryProvider.overrideWithValue(store),
        caseListProvider
            .overrideWith((ref) => Stream.value(store.items.values.toList())),
        aiServiceProvider.overrideWithValue(ai),
        exampleRepositoryProvider
            .overrideWithValue(ExampleRepository()..seedForTesting(const [])),
        rulesProvider.overrideWith((ref) async => []),
      ],
      child: MaterialApp(home: page),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> ask(WidgetTester tester, String q) async {
    await tester.enterText(find.byType(TextField).first, q);
    await tester.tap(find.text('提问'));
    await tester.pumpAndSettle();
  }

  group('AI page', () {
    testWidgets('a failed analysis does not block asking', (tester) async {
      await show(tester, const AiAnalysisPage());
      expect(find.textContaining('429'), findsOneWidget);
      await ask(tester, 'A 破财\nB 发财');
      expect(find.textContaining('答案：B'), findsOneWidget);
    });

    testWidgets('one tap on 未应验 saves the case with verdict and feedback',
        (tester) async {
      await show(tester, const AiAnalysisPage(autoAnalyze: false));
      expect(ai.analyses, 0);
      await ask(tester, 'A 破财\nB 发财');
      expect(store.items, isEmpty);

      await tester.tap(find.text('未应验'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '答案是A');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      final c = store.items.values.single;
      expect(c.engineVersion, BaziAnalysisService.kEngineVersion);
      final q = c.claims.singleWhere((c) => c.kind == ClaimKind.qa);
      expect(q.verdict, ClaimVerdict.miss);
      expect(q.note, '答案是A');
    });

    testWidgets('feedback typed just before leaving is kept', (tester) async {
      await show(tester, const AiAnalysisPage(autoAnalyze: false));
      await ask(tester, '一？');
      await tester.tap(find.text('应验'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '准');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      final q = store.items.values.single.claims
          .singleWhere((c) => c.kind == ClaimKind.qa);
      expect(q.note, '准');
    });

    testWidgets('earlier questions are there on coming back', (tester) async {
      await show(tester, const AiAnalysisPage(autoAnalyze: false));
      await ask(tester, '一？');
      await tester.tap(find.text('先存着，以后再判'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());

      await show(tester, const AiAnalysisPage(autoAnalyze: false));
      expect(find.text('一？'), findsOneWidget);
      expect(find.textContaining('已存入案例库'), findsOneWidget);
    });
  });

  group('case page', () {
    CaseRecord saved() => CaseRecord(
          id: 'c1',
          title: '客户A',
          input: kTestInput,
          baziString: '己巳 丙子 丙寅 甲午',
          scopeLabel: '整体命局',
          engineVersion: BaziAnalysisService.kEngineVersion,
          structureSummary: '格局：正官格',
          claims: [
            const PredictedClaim(
                id: 'structure',
                kind: ClaimKind.structure,
                title: '正官格·成格',
                detail: ''),
            CaseRecord.qaClaim('一？', '答案：A'),
          ],
          createdAt: DateTime(2026),
        );

    testWidgets('the question comes first, engine claims fold away',
        (tester) async {
      store.items['c1'] = saved();
      await show(tester, const CaseDetailPage(caseId: 'c1'));
      expect(find.text('一？'), findsOneWidget);
      expect(find.text('正官格·成格'), findsNothing);
      await tester.tap(find.textContaining('引擎推演条目（1 条'));
      await tester.pumpAndSettle();
      expect(find.text('正官格·成格'), findsOneWidget);
    });

    testWidgets('leaving with unsaved changes asks, and can save',
        (tester) async {
      store.items['c1'] = saved();
      await show(tester, const CaseListPage());
      await tester.tap(find.text('客户A'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('未应验'));
      await tester.pump();

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('回填还没保存'), findsOneWidget);
      await tester.tap(find.text('保存并离开'));
      await tester.pumpAndSettle();
      expect(find.byType(CaseDetailPage), findsNothing);
      expect(store.items['c1']!.claims.last.verdict, ClaimVerdict.miss);
    });

    testWidgets('a question asked via 继续问 survives the next save here',
        (tester) async {
      store.items['c1'] = saved();
      await show(tester, const CaseDetailPage(caseId: 'c1'));
      await tester.tap(find.textContaining('继续问'));
      await tester.pumpAndSettle();
      expect(ai.analyses, 0); // came to ask, not to spend a call
      await ask(tester, '二？');
      await tester.tap(find.text('应验').first);
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.text('二？'), findsOneWidget);
      await tester.enterText(
          find.widgetWithText(TextField, '案例名称'), '客户B');
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存回填'));
      await tester.pumpAndSettle();
      final c = store.items['c1']!;
      expect(c.title, '客户B');
      expect(c.claims.map((c) => c.title), containsAll(['一？', '二？']));
    });

    testWidgets('search looks inside questions and feedback', (tester) async {
      store.items['c1'] = saved();
      store.items['c2'] = CaseRecord.fromJson({
        ...saved().toJson(),
        'id': 'c2',
        'title': '客户C',
        'claims': [
          CaseRecord.qaClaim('A 破财 B 发财', '').copyWith(note: '开店').toJson(),
        ],
      });
      await show(tester, const CaseListPage());
      await tester.enterText(find.byType(TextField), '己巳 开店');
      await tester.pumpAndSettle();
      expect(find.text('客户C'), findsOneWidget);
      expect(find.text('客户A'), findsNothing);
    });
  });

  group('chart page', () {
    testWidgets('opens on the current year and can jump to another',
        (tester) async {
      await show(tester, const ChartPage(), width: 320);
      expect(find.textContaining('AI 分析此流年（'), findsOneWidget);
      expect(find.textContaining('今 '), findsWidgets);

      await tester.tap(find.text('按年份'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '2009');
      await tester.tap(find.text('跳转'));
      await tester.pumpAndSettle();
      expect(find.text('AI 分析此流年（2009 己丑）'), findsOneWidget);

      await tester.tap(find.text('按年份'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '1991');
      await tester.tap(find.text('跳转'));
      await tester.pumpAndSettle();
      expect(find.textContaining('还没起运'), findsOneWidget);
    });
  });

  group('input page', () {
    Future<void> paste(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField).first, text);
      await tester.tap(find.text('识别'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
    }

    testWidgets('a pasted date fills the form', (tester) async {
      await show(tester, const InputPage(), chart: false);
      await paste(tester, '1973年5月17日 18:14 女');
      expect(find.text('1973'), findsOneWidget);
      expect(find.text('18'), findsOneWidget);
      expect(find.textContaining('已填入下方'), findsOneWidget);
    });

    testWidgets('pasted 四柱 without a gender lists dates and asks',
        (tester) async {
      await show(tester, const InputPage(), chart: false);
      await paste(tester, '癸丑 丁巳 癸丑 辛酉');
      expect(find.textContaining('没写男女'), findsOneWidget);
      expect(find.textContaining('公历 1973-05-17'), findsOneWidget);
      expect(find.byType(ChartPage), findsNothing);
    });

    testWidgets('with a gender and one match it opens the chart, and is '
        'remembered', (tester) async {
      await show(tester, const InputPage(), chart: false);
      await paste(tester, '坤造 戊辰 甲寅 辛亥 乙未');
      expect(find.byType(ChartPage), findsOneWidget);
      // 2048 matches these pillars too, but nobody has been born then.
      expect(find.textContaining('女命'), findsOneWidget);
      expect((await RecentChartStore().load()).single.baziString,
          '戊辰 甲寅 辛亥 乙未');

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('戊辰 甲寅 辛亥 乙未 女'), findsOneWidget);
    });

    testWidgets('a 农历 date that does not exist is explained', (tester) async {
      await show(tester, const InputPage(), chart: false);
      await paste(tester, '农历1990年闰7月3日 8:00 男');
      await tester.tap(find.text('排 盘'));
      await tester.pumpAndSettle();
      expect(find.textContaining('这个农历日期不存在'), findsOneWidget);
      expect(find.byType(ChartPage), findsNothing);
    });

    testWidgets('31 January then February does not break the day list',
        (tester) async {
      await show(tester, const InputPage(), chart: false);
      await paste(tester, '1990年1月31日 8:00 男');
      await tester.tap(find.text('1').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('2').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('28'), findsOneWidget);
    });
  });
}
