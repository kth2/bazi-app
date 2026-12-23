import 'dart:async';

import 'package:bazi_app/core/cases/case_record.dart';
import 'package:bazi_app/core/cases/cases_db.dart';
import 'package:bazi_app/core/models/birth_input.dart';

const kTestInput = BirthInput(
  calendarType: CalendarType.solar,
  year: 1990,
  month: 1,
  day: 1,
  hour: 12,
  minute: 0,
  gender: Gender.male,
  location: '北京',
  longitude: 116.41,
);

/// An in-memory journal. Every call yields first, so overlapping
/// read-modify-writes interleave here the way they do against a database.
class MemoryCaseStore implements CaseStore {
  final Map<String, CaseRecord> items;

  MemoryCaseStore([List<CaseRecord> initial = const []])
      : items = {for (final c in initial) c.id: c};

  @override
  Future<List<CaseRecord>> all() async {
    await null;
    return items.values.toList();
  }

  @override
  Stream<List<CaseRecord>> watchAll() => Stream.value(items.values.toList());

  @override
  Future<CaseRecord?> byId(String id) async {
    await null;
    return items[id];
  }

  @override
  Future<void> save(CaseRecord record) async {
    await null;
    items[record.id] = record;
  }

  @override
  Future<void> delete(String id) async => items.remove(id);

  @override
  Future<CaseRecord?> findExisting({
    required String baziString,
    required Gender gender,
    required String scopeLabel,
  }) =>
      throw UnimplementedError();

  @override
  Future<List<CaseRecord>> due([DateTime? now]) async => const [];

  @override
  Future<String> exportJson() async =>
      CaseRecord.encodeExport(items.values.toList());
}
