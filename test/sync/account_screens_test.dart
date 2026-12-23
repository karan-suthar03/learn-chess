// Widget tests for the account screens: signing up or logging in on the
// first screen, a saved session, the server being away, and logging out.
// Set SHOTS=/some/dir to also save the screens as PNGs.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/app/sound.dart';
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/main.dart';
import 'package:learn_chess/screens/home_screen.dart';
import 'package:learn_chess/screens/onboarding_screen.dart';
import 'package:learn_chess/progress/progress.dart';
import 'package:learn_chess/screens/settings_screen.dart';
import 'package:learn_chess/sync/api.dart';
import 'package:learn_chess/sync/sync_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_server.dart';

final outDir = Platform.environment['SHOTS'];
final boundaryKey = GlobalKey();

Future<void> loadFonts() async {
  Future<void> load(String family, String asset) async {
    final loader = FontLoader(family)..addFont(rootBundle.load(asset));
    await loader.load();
  }

  await load('Nunito', 'assets/fonts/Nunito.ttf');
  await load('Fraunces', 'assets/fonts/Fraunces.ttf');
  final root = Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter';
  final icons = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (!icons.existsSync()) return;
  final loader = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
  await loader.load();
}

/// Lets async work (the fake server, storage) finish between frames.
Future<void> settle(WidgetTester tester, [String? name]) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 300));
  }
  if (name == null || outDir == null) return;
  await tester.runAsync(() async {
    final boundary = boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$outDir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeServer server;
  late Course course;

  setUpAll(() async {
    await preloadScreens();
    course = await Course.load(rootBundle);
    if (outDir == null) return;
    Directory(outDir!).createSync(recursive: true);
    await loadFonts();
  });

  Future<(Progress, SyncService)> boot(WidgetTester tester, {bool onboarded = true}) async {
    tester.view.physicalSize = const Size(390, 844) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    server = FakeServer();
    return (await tester.runAsync(() async {
      final p = Progress();
      await p.load();
      p.onboarded = onboarded;
      final s = SyncService(
        api: ChessApi('https://chess.test', client: server.client()),
        progress: p,
        debounce: Duration.zero,
        interval: Duration.zero,
      );
      await s.start();
      return (p, s);
    }))!;
  }

  Widget app(Progress p, SyncService s) => RepaintBoundary(
        key: boundaryKey,
        child: LearnChessApp(course: course, progress: p, sounds: Sounds(), sync: s),
      );

  testWidgets('the first screen asks to create an account; progress comes along',
      (tester) async {
    final (p, s) = await boot(tester);
    // Progress made on this device before accounts were needed.
    p.completeLesson(course.lessons.first, stars: 3, accuracy: 1);
    await tester.pumpWidget(app(p, s));
    await settle(tester, 'account_gate_create');
    expect(find.byKey(const Key('account-gate')), findsOneWidget);
    expect(find.textContaining('comes with you'), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);

    await tester.enterText(find.byKey(const Key('account-email')), 'ann@example.test');
    await tester.enterText(find.byKey(const Key('account-password')), 'short');
    await tester.tap(find.byKey(const Key('account-submit')));
    await settle(tester, 'account_gate_error');
    expect(find.text('Use a password of at least 8 characters.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('account-password')), 'a good password');
    await tester.tap(find.byKey(const Key('account-submit')));
    await settle(tester, 'account_gate_home');
    expect(s.signedIn, isTrue);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(server.records, hasLength(1));
    final saved = server.records.values.single['data'] as Map;
    expect((saved['lessons'] as Map).keys, contains(course.lessons.first.id));

    // Logging out from Settings goes back to the first screen.
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
    await settle(tester, 'account_settings_signed_in');
    expect(find.text('ann@example.test'), findsOneWidget);
    await tester.tap(find.byKey(const Key('account-logout')));
    await settle(tester);
    expect(s.signedIn, isFalse);
    expect(p.lessons, isEmpty);
    expect(find.byKey(const Key('account-gate')), findsOneWidget);
  });

  testWidgets('log in on the first screen and go straight home', (tester) async {
    final (p, s) = await boot(tester, onboarded: false);
    // The account already has progress from another device.
    server.users['ann@example.test'] = (id: 'u0', password: 'a good password');
    server.writeAs('ann@example.test', {
      'ep': 0,
      'onboarded': true,
      'lessons': {
        course.lessons.first.id: {'s': 3, 'a': 1, 't': '2026-12-20T10:00:00.000Z'}
      },
    });
    await tester.pumpWidget(app(p, s));
    await settle(tester);
    await tester.tap(find.text('I already have an account'));
    await settle(tester, 'account_gate_login');
    expect(find.text('Welcome back'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('account-email')), 'ann@example.test');
    await tester.enterText(find.byKey(const Key('account-password')), 'wrong password');
    await tester.tap(find.byKey(const Key('account-submit')));
    await settle(tester);
    expect(find.text('That email and password don\'t match.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('account-password')), 'a good password');
    await tester.tap(find.byKey(const Key('account-submit')));
    await settle(tester, 'account_logged_in_home');
    expect(p.onboarded, isTrue);
    expect(p.isDone(course.lessons.first.id), isTrue);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(OnboardingScreen), findsNothing);
  });

  testWidgets('a new account goes on to the welcome questions', (tester) async {
    final (p, s) = await boot(tester, onboarded: false);
    await tester.pumpWidget(app(p, s));
    await settle(tester);
    expect(find.textContaining('Create a free account to start'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('account-email')), 'bo@example.test');
    await tester.enterText(find.byKey(const Key('account-password')), 'a good password');
    await tester.tap(find.byKey(const Key('account-submit')));
    await settle(tester);
    expect(s.signedIn, isTrue);
    expect(find.byType(OnboardingScreen), findsOneWidget);
  });

  testWidgets('when the server can\'t be reached, the first screen says so and offers a retry',
      (tester) async {
    final (p, s) = await boot(tester);
    server.online = false;
    await tester.pumpWidget(app(p, s));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('account-email')), 'ann@example.test');
    await tester.enterText(find.byKey(const Key('account-password')), 'a good password');
    await tester.tap(find.byKey(const Key('account-submit')));
    await settle(tester, 'account_gate_offline');
    expect(find.textContaining('Can\'t reach the server'), findsOneWidget);
    expect(find.text('TRY AGAIN'), findsOneWidget);
    expect(s.signedIn, isFalse);

    server.online = true;
    await tester.tap(find.byKey(const Key('account-submit')));
    await settle(tester);
    expect(s.signedIn, isTrue);
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('a saved session goes straight in, also offline', (tester) async {
    tester.view.physicalSize = const Size(390, 844) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'account_v1': '{"token":"t1","id":"u1","email":"ann@example.test"}',
    });
    server = FakeServer()..online = false;
    final (p, s) = (await tester.runAsync(() async {
      final p = Progress();
      await p.load();
      p.onboarded = true;
      final s = SyncService(
        api: ChessApi('https://chess.test', client: server.client()),
        progress: p,
        debounce: Duration.zero,
        interval: Duration.zero,
      );
      await s.start();
      return (p, s);
    }))!;
    await tester.pumpWidget(app(p, s));
    await settle(tester);
    expect(s.signedIn, isTrue);
    expect(find.byKey(const Key('account-gate')), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('without a server address there is no account section', (tester) async {
    tester.view.physicalSize = const Size(390, 844) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final p = (await tester.runAsync(() async {
      final p = Progress();
      await p.load();
      return p..onboarded = true;
    }))!;
    await tester.pumpWidget(LearnChessApp(course: course, progress: p, sounds: Sounds()));
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
    await settle(tester);
    expect(find.byKey(const Key('account-create')), findsNothing);
    expect(find.byKey(const Key('account-gate')), findsNothing);
    expect(find.text('Daily goal'), findsOneWidget);
  });
}
