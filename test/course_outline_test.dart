// The course opens from assets/course/outline.json and fetches each unit's
// exercises when needed. These tests check that the outline matches the unit
// files (run `python3 tool/make_outline.py` after changing a unit) and that
// lessons load on demand.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/lessons/model.dart';

/// Counts the files the course asks the bundle for.
class CountingBundle extends CachingAssetBundle {
  final requested = <String>[];

  @override
  Future<ByteData> load(String key) {
    requested.add(key);
    return rootBundle.load(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the outline matches the unit files', () {
    final index = jsonDecode(File('assets/course/index.json').readAsStringSync()) as Map;
    final outline = jsonDecode(File('assets/course/outline.json').readAsStringSync()) as Map;
    final outlineUnits = {
      for (final s in outline['stages'] as List)
        for (final u in s['units'] as List) u['file']: u,
    };
    var count = 0;
    for (final s in index['stages'] as List) {
      for (final file in s['units'] as List) {
        final f = File('assets/course/$file');
        if (!f.existsSync()) continue;
        final unit = Unit.fromJson(jsonDecode(f.readAsStringSync()) as Map<String, dynamic>);
        final o = outlineUnits[file];
        const hint = 'outline.json is out of date: run python3 tool/make_outline.py';
        expect(o, isNotNull, reason: '$file missing. $hint');
        final lessons = (o['lessons'] as List).cast<Map>();
        expect(lessons.map((l) => l['id']), unit.lessons.map((l) => l.id), reason: hint);
        for (var i = 0; i < lessons.length; i++) {
          final l = Lesson.fromOutline(lessons[i].cast<String, dynamic>());
          final full = unit.lessons[i];
          expect(l.title, full.title, reason: hint);
          expect(l.goal, full.goal, reason: hint);
          expect(l.intro, full.intro, reason: hint);
          expect(l.isCheckpoint, full.isCheckpoint, reason: hint);
          expect(l.stepCount, full.stepCount, reason: '${l.id}: $hint');
          expect(l.taskCount, full.taskCount, reason: '${l.id}: $hint');
          expect(l.patterns, full.patterns, reason: '${l.id}: $hint');
          count++;
        }
      }
    }
    expect(count, greaterThan(300));
  });

  test('opening the course reads one file; a lesson fetches only its unit', () async {
    final bundle = CountingBundle();
    final course = await Course.load(bundle);
    expect(bundle.requested, ['assets/course/outline.json']);
    expect(course.lessons.length, greaterThan(300));
    expect(course.lessons.every((l) => !l.loaded), isTrue);

    final lesson = course.lessons.elementAt(5);
    expect(() => lesson.exercises, throwsStateError);
    await Future.wait([course.loadLesson(lesson), course.loadLesson(lesson)]);
    expect(bundle.requested, hasLength(2), reason: 'one fetch, shared');
    expect(lesson.exercises, isNotEmpty);
    expect(lesson.stepCount, lesson.exercises.length);
    expect(course.unitOf(lesson).loaded, isTrue);
    expect(course.lessons.where((l) => l.loaded).length, course.unitOf(lesson).lessons.length);
  });

  test('a review fetches the units that teach its patterns', () async {
    final course = await Course.load(CountingBundle());
    final pattern = course.lessons.firstWhere((l) => l.patterns.isNotEmpty).patterns.first;
    expect(course.patterns[pattern], isNull);
    await course.loadPatterns([pattern]);
    expect(course.patterns[pattern], isNotEmpty);
  });

  test('everything loads for tools and tests', () async {
    final course = await Course.load(CountingBundle());
    await course.loadAll();
    expect(course.lessons.every((l) => l.loaded), isTrue);
  });
}
