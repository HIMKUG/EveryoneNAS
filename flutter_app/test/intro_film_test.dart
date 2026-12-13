import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lanvault_app/features/intro/intro_film.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lanvault_app/theme/brand_mark.dart';

void main() {
  testWidgets(
      'the last frame meets the measured header mark before the deadline',
      (tester) async {
    final key = GlobalKey();
    var ends = 0;
    await tester.pumpWidget(MaterialApp(
        home: Stack(fit: StackFit.expand, children: [
      Positioned(
          left: 31, top: 17, child: SizedBox.square(key: key, dimension: 26)),
      IntroFilm(landing: key, onFinished: () => ends++),
    ])));
    await tester.pump(const Duration(milliseconds: 2910));
    final mark = find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.painter is NasMark);
    expect(tester.getRect(mark), tester.getRect(find.byKey(key)));
    expect(ends, 0);
    await tester.pump(const Duration(milliseconds: 90));
    expect(ends, 1);
  });

  testWidgets('intro ends once at the three-second deadline', (tester) async {
    var finishes = 0;
    await tester
        .pumpWidget(MaterialApp(home: IntroFilm(onFinished: () => finishes++)));
    await tester.pump(const Duration(milliseconds: 2999));
    expect(finishes, 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(finishes, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(finishes, 1);
  });

  testWidgets('skip stays reachable at 320 px and cancels the deadline',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var finishes = 0;
    await tester
        .pumpWidget(MaterialApp(home: IntroFilm(onFinished: () => finishes++)));
    for (final ms in [540, 510, 420, 870]) {
      await tester.pump(Duration(milliseconds: ms));
      expect(tester.takeException(), isNull);
    }
    expect(finishes, 0);
    await tester.tap(find.text('跳过'));
    expect(finishes, 1);
    await tester.pump(const Duration(seconds: 3));
    expect(finishes, 1);
  });

  testWidgets('Escape and space can skip from the keyboard', (tester) async {
    for (final key in [LogicalKeyboardKey.escape, LogicalKeyboardKey.space]) {
      var finishes = 0;
      await tester.pumpWidget(MaterialApp(
          home: IntroFilm(key: ValueKey(key), onFinished: () => finishes++)));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.sendKeyEvent(key);
      expect(finishes, 1);
    }
  });

  testWidgets('removing the intro cancels an outstanding completion',
      (tester) async {
    var finishes = 0;
    await tester
        .pumpWidget(MaterialApp(home: IntroFilm(onFinished: () => finishes++)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    expect(finishes, 0);
  });
}
