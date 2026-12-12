import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lanvault_app/bridge/lanvault_bridge.dart';
import 'package:lanvault_app/theme/neu_theme.dart';

void main() {
  test('小时快照使用中文保留层级', () {
    const item = SnapshotSummaryModel(
      snapshotId: 'hour',
      vaultId: 'v',
      deviceId: 'd',
      retentionTier: 'hourly',
      fileCount: 1,
      totalBytes: 4,
      createdAt: '1797118200',
    );
    expect(item.retentionLabel, '每小时');
  });

  testWidgets('窄屏详情可在放大文字下关闭', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: buildLanVaultTheme(brightness: Brightness.dark),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(1.25)),
        child: child!,
      ),
      home: Scaffold(
          body: Builder(
              builder: (context) => NeuButton(
                    label: '打开',
                    onPressed: () => showInspector<void>(
                        context, '备份位置', (_) => const Text('主备份文件夹'),
                        width: 800),
                  ))),
    ));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('主备份文件夹'), findsOneWidget);
    expect(
        tester.getRect(find.byTooltip('关闭详情')).right, lessThanOrEqualTo(360));
    await tester.tap(find.byTooltip('关闭详情'));
    await tester.pumpAndSettle();
    expect(find.text('主备份文件夹'), findsNothing);
  });
}
