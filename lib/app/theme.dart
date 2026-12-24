import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Design tokens for the app: a calm, paper-and-walnut look.
///
/// Every colour used in the UI should come from [Palette] so light and dark
/// themes stay consistent.
@immutable
class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.paper,
    required this.surface,
    required this.surfaceRaised,
    required this.ink,
    required this.inkSoft,
    required this.inkFaint,
    required this.line,
    required this.moss,
    required this.mossSoft,
    required this.amber,
    required this.amberSoft,
    required this.clay,
    required this.claySoft,
    required this.sky,
    required this.plum,
    required this.teal,
    required this.rose,
    required this.boardLight,
    required this.boardDark,
    required this.boardCoordLight,
    required this.boardCoordDark,
    required this.lastMove,
    required this.selected,
    required this.star,
  });

  /// Page background.
  final Color paper;

  /// Cards and sheets.
  final Color surface;
  final Color surfaceRaised;

  /// Main text.
  final Color ink;
  final Color inkSoft;
  final Color inkFaint;
  final Color line;

  /// Primary accent (progress, correct, continue).
  final Color moss;
  final Color mossSoft;

  /// Secondary accent (hints, stars, attention).
  final Color amber;
  final Color amberSoft;

  /// Mistakes, gently.
  final Color clay;
  final Color claySoft;

  /// Information.
  final Color sky;

  /// Task colours (see TaskKind): questions, playing on, guessing.
  final Color plum;
  final Color teal;
  final Color rose;

  final Color boardLight;
  final Color boardDark;
  final Color boardCoordLight;
  final Color boardCoordDark;
  final Color lastMove;
  final Color selected;
  final Color star;

  static const light = Palette(
    paper: Color(0xFFF5EFE3),
    surface: Color(0xFFFFFBF3),
    surfaceRaised: Color(0xFFFFFFFF),
    ink: Color(0xFF2A2823),
    inkSoft: Color(0xFF5E5A50),
    inkFaint: Color(0xFF948E80),
    line: Color(0xFFE4DCCB),
    moss: Color(0xFF3E6B4E),
    mossSoft: Color(0xFFDCE8DC),
    amber: Color(0xFFC98A1E),
    amberSoft: Color(0xFFF6E6C4),
    clay: Color(0xFFB4553D),
    claySoft: Color(0xFFF5DDD4),
    sky: Color(0xFF3F6E8F),
    plum: Color(0xFF7A5488),
    teal: Color(0xFF2B7A78),
    rose: Color(0xFFA84A6B),
    boardLight: Color(0xFFEEE2CA),
    boardDark: Color(0xFFB58C63),
    boardCoordLight: Color(0xFF9C7754),
    boardCoordDark: Color(0xFFF3E9D6),
    lastMove: Color(0x66D9B44A),
    selected: Color(0x803E6B4E),
    star: Color(0xFFE0A030),
  );

  static const dark = Palette(
    paper: Color(0xFF181917),
    surface: Color(0xFF22241F),
    surfaceRaised: Color(0xFF2B2E28),
    ink: Color(0xFFECE6D8),
    inkSoft: Color(0xFFB9B2A2),
    inkFaint: Color(0xFF7F7A6E),
    line: Color(0xFF34372F),
    moss: Color(0xFF86B394),
    mossSoft: Color(0xFF2A3A2E),
    amber: Color(0xFFE2AD4F),
    amberSoft: Color(0xFF3E3423),
    clay: Color(0xFFE08A72),
    claySoft: Color(0xFF412A23),
    sky: Color(0xFF86AFCB),
    plum: Color(0xFFBE9BCB),
    teal: Color(0xFF6FBAB5),
    rose: Color(0xFFDC8FAA),
    boardLight: Color(0xFFCDBB98),
    boardDark: Color(0xFF8A6748),
    boardCoordLight: Color(0xFF7A5A3E),
    boardCoordDark: Color(0xFFE6D8BC),
    lastMove: Color(0x66E2B84C),
    selected: Color(0x8086B394),
    star: Color(0xFFF0B341),
  );

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(ThemeExtension<Palette>? other, double t) {
    if (other is! Palette) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return Palette(
      paper: l(paper, other.paper),
      surface: l(surface, other.surface),
      surfaceRaised: l(surfaceRaised, other.surfaceRaised),
      ink: l(ink, other.ink),
      inkSoft: l(inkSoft, other.inkSoft),
      inkFaint: l(inkFaint, other.inkFaint),
      line: l(line, other.line),
      moss: l(moss, other.moss),
      mossSoft: l(mossSoft, other.mossSoft),
      amber: l(amber, other.amber),
      amberSoft: l(amberSoft, other.amberSoft),
      clay: l(clay, other.clay),
      claySoft: l(claySoft, other.claySoft),
      sky: l(sky, other.sky),
      plum: l(plum, other.plum),
      teal: l(teal, other.teal),
      rose: l(rose, other.rose),
      boardLight: l(boardLight, other.boardLight),
      boardDark: l(boardDark, other.boardDark),
      boardCoordLight: l(boardCoordLight, other.boardCoordLight),
      boardCoordDark: l(boardCoordDark, other.boardCoordDark),
      lastMove: l(lastMove, other.lastMove),
      selected: l(selected, other.selected),
      star: l(star, other.star),
    );
  }
}

extension PaletteContext on BuildContext {
  Palette get palette => Theme.of(this).extension<Palette>()!;
  TextTheme get text => Theme.of(this).textTheme;
}

/// Spacing scale (multiples of 4).
abstract final class Gap {
  static const double xs = 4;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 24;
  static const double xxl = 32;
  static const double huge = 48;
}

abstract final class Radii {
  static const double s = 10;
  static const double m = 16;
  static const double l = 24;
}

/// Motion durations. Kept short and soft.
abstract final class Motion {
  static const fast = Duration(milliseconds: 140);
  static const medium = Duration(milliseconds: 240);
  static const slow = Duration(milliseconds: 420);
  static const curve = Curves.easeOutCubic;
}

ThemeData buildTheme(Brightness brightness) {
  final p = brightness == Brightness.light ? Palette.light : Palette.dark;
  final base = ThemeData(
    brightness: brightness,
    useMaterial3: true,
    fontFamily: 'Nunito',
    colorScheme: ColorScheme.fromSeed(
      seedColor: p.moss,
      brightness: brightness,
      surface: p.surface,
      primary: p.moss,
      secondary: p.amber,
      error: p.clay,
    ),
    scaffoldBackgroundColor: p.paper,
    extensions: [p],
  );
  TextStyle display(double size, FontWeight w) => TextStyle(
        fontFamily: 'Fraunces',
        fontSize: size,
        fontWeight: w,
        color: p.ink,
        height: 1.15,
        letterSpacing: -0.2,
      );
  TextStyle body(double size, FontWeight w, Color c) => TextStyle(
        fontFamily: 'Nunito',
        fontSize: size,
        fontWeight: w,
        color: c,
        height: 1.4,
      );
  return base.copyWith(
    textTheme: TextTheme(
      displayLarge: display(40, FontWeight.w600),
      displayMedium: display(32, FontWeight.w600),
      displaySmall: display(26, FontWeight.w600),
      headlineMedium: display(24, FontWeight.w600),
      headlineSmall: display(20, FontWeight.w600),
      titleLarge: body(19, FontWeight.w800, p.ink),
      titleMedium: body(16, FontWeight.w800, p.ink),
      titleSmall: body(14, FontWeight.w800, p.inkSoft),
      bodyLarge: body(17, FontWeight.w500, p.ink),
      bodyMedium: body(15, FontWeight.w500, p.ink),
      bodySmall: body(13, FontWeight.w600, p.inkSoft),
      labelLarge: body(16, FontWeight.w800, p.ink),
      labelMedium: body(13, FontWeight.w800, p.inkSoft),
      labelSmall: body(11, FontWeight.w800, p.inkFaint),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: p.paper,
      foregroundColor: p.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      systemOverlayStyle: brightness == Brightness.light
          ? SystemUiOverlayStyle.dark
          : SystemUiOverlayStyle.light,
    ),
    dividerTheme: DividerThemeData(color: p.line, thickness: 1, space: 1),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.macOS: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
    }),
  );
}
