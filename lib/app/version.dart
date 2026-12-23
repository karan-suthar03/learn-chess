import 'package:flutter/foundation.dart';

/// The app's version, the same as in pubspec.yaml (a test checks that).
const appVersion = '0.3.3';

/// Where this copy of the app runs, in a few words.
String get appPlatform {
  if (kIsWeb) return 'the web app';
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => 'the Android app',
    TargetPlatform.iOS => 'the iPhone app',
    _ => 'the desktop app',
  };
}
