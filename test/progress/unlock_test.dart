import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/progress/progress.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('lessons before the chosen start are open, later ones wait', () {
    SharedPreferences.setMockInitialValues({});
    final lessons = [
      for (var i = 0; i < 5; i++)
        Lesson(id: 'l$i', title: '$i', goal: '', exercises: const []),
    ];
    final course = Course([
      Stage(id: 's', number: 1, title: '', band: '', description: '', units: [
        Unit(id: 'u', title: '', subtitle: '', icon: 'p', lessons: lessons),
      ]),
    ]);
    List<bool> open(Progress p) =>
        [for (final l in lessons) p.isUnlocked(course, l)];
    expect(open(Progress()), [true, false, false, false, false]);
    expect(open(Progress()..startLessonId = 'l2'),
        [true, true, true, false, false]);
    expect(open(Progress()..startLessonId = 'gone').skip(1),
        everyElement(isFalse));
  });
}
