import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lanvault_app/theme/neu_theme.dart';

void main() {
  for (final scale in ControlSize.values) {
    testWidgets('aligned field, selection and action at ${scale.name} size',
        (tester) async {
      final controller = TextEditingController(text: 'Projects');
      addTearDown(controller.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: buildLanVaultTheme(),
        home: Scaffold(
            body: Center(
                child: Row(children: [
          Expanded(child: NeuInsetField(size: scale, controller: controller)),
          SizedBox(width: scale.gap),
          Expanded(
              child: NeuDropdown<int>(
                  size: scale,
                  value: 1,
                  options: const [NeuDropdownOption(value: 1, label: 'Daily')],
                  onChanged: (_) {})),
          SizedBox(width: scale.gap),
          NeuButton(size: scale, label: 'Save', onPressed: () {}),
        ]))),
      ));
      final field = find.byType(NeuInsetField);
      final choice = find.byType(NeuDropdown<int>);
      final button = find.byType(NeuButton);
      final expected =
          Theme.of(tester.element(field)).platform == TargetPlatform.android
              ? 48.0
              : scale.height;
      for (final control in [field, choice, button]) {
        expect(tester.getSize(control).height, expected);
        expect(tester.getCenter(control).dy, tester.getCenter(field).dy);
      }
      expect(tester.getTopLeft(choice).dx - tester.getTopRight(field).dx,
          closeTo(scale.gap, 0.01));
      await tester.tap(field);
      await tester.pumpAndSettle();
      expect(tester.getSize(field).height, expected);
      expect(tester.takeException(), isNull);
    },
        variant: TargetPlatformVariant(
            <TargetPlatform>{TargetPlatform.windows, TargetPlatform.android}));
  }

  testWidgets('full width changes horizontal fit without changing height',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        theme: buildLanVaultTheme(),
        home: Scaffold(
            body: Column(children: [
          NeuButton(label: 'Send', onPressed: () {}),
          NeuButton(label: 'Send', expanded: true, onPressed: () {}),
        ]))));
    final compact = tester.getSize(find.byType(NeuButton).first);
    final full = tester.getSize(find.byType(NeuButton).last);
    expect(full.width, greaterThan(compact.width));
    expect(full.height, compact.height);
  });
}
