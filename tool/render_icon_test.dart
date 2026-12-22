// Renders the app icon to PNG. Run: ICON_OUT=/tmp/icon flutter test tool/render_icon_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const moss = Color(0xFF3E6B4E);
const paper = Color(0xFFF5EFE3);

Future<void> render(WidgetTester tester, String name, Widget child) async {
  final key = GlobalKey();
  tester.view.physicalSize = const Size(1024, 1024);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(Directionality(
    textDirection: TextDirection.ltr,
    child: RepaintBoundary(key: key, child: SizedBox(width: 1024, height: 1024, child: child)),
  ));
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pump();
  }
  await tester.runAsync(() async {
    final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await b.toImage();
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    File('${Platform.environment['ICON_OUT']}/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
  });
}

void main() {
  testWidgets('icon', (tester) async {
    final svg = File('assets/pieces/wN.svg').readAsStringSync();
    Widget knight(double size) => SvgPicture.string(svg, width: size, height: size);
    // Full-bleed square (Android crops to its own mask, web uses as-is).
    await render(tester, 'full', Container(color: moss, alignment: Alignment.center, child: knight(900)));
    // Foreground only, with safe-zone padding, for adaptive icons.
    await render(tester, 'foreground', Container(color: const Color(0x00000000), alignment: Alignment.center, child: knight(640)));
    // Maskable web icon: knight inside the 80% safe zone.
    await render(tester, 'maskable', Container(color: moss, alignment: Alignment.center, child: knight(720)));
  });
}
