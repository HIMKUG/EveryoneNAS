import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:lanvault_app/bridge/lanvault_bridge.dart';
import 'package:lanvault_app/features/backup/backup_screen.dart';
import 'package:lanvault_app/features/dashboard/dashboard_screen.dart';
import 'package:lanvault_app/theme/neu_theme.dart';

class _Workspace implements LanVaultBridge {
  @override
  Future<RoleMode> getRoleMode() async => RoleMode.dual;
  @override
  final serverStateVersion = ValueNotifier<int>(0);
  @override
  final pairedPeersNotifier = ValueNotifier<List<PairedPeerModel>>([]);
  @override
  Stream<SyncProgressEvent> subscribeSyncProgress() => const Stream.empty();
  @override
  Future<SystemOverviewModel> getSystemOverview() async =>
      const SystemOverviewModel(
          serverRunning: true,
          serverPort: 7842,
          lanIp: '192.0.2.10',
          pairingPin: '',
          pairingQrUri: '',
          vaultUsedBytes: 200,
          vaultQuotaBytes: 1000,
          vaultCount: 1,
          pairedPeerCount: 1,
          onlinePeerCount: 1,
          syncRuleCount: 1,
          bitRotHealth: BitRotHealth.healthy,
          corruptedChunks: 0,
          recentActivities: []);
  @override
  Future<List<VaultSummaryModel>> listVaults() async => const [
        VaultSummaryModel(
            vaultId: 'a',
            name: 'Design archive',
            poolMode: 'single',
            quotaBytes: 1000,
            usedBytes: 200,
            e2eeEnabled: true,
            volumes: [])
      ];
  @override
  Future<List<SyncRuleModel>> listSyncRules() async => const [
        SyncRuleModel(
            ruleId: 'x',
            localDir: r'D:\Design',
            targetVaultId: 'a',
            enabled: true)
      ];
  @override
  Future<BackupStorageConfigModel> getBackupStorageConfig() async =>
      const BackupStorageConfigModel(primaryDir: r'D:\Archive');
  @override
  Future<bool> getSyncPaused() async => false;
  @override
  Future<List<GroupRuleViewModel>> listGroupRules({String? groupId}) async =>
      [];
  @override
  Future<List<DeviceGroupViewModel>> listDeviceGroups() async => [];
  @override
  Future<List<MirrorRootModel>> listMirrorRoots() async => [];
  @override
  Future<List<PairedPeerModel>> refreshPairedPeers() async => [];
  @override
  Future<List<SnapshotSummaryModel>> listSnapshots({String? vaultId}) async =>
      const [
        SnapshotSummaryModel(
            snapshotId: 'snapshot-1',
            vaultId: 'a',
            deviceId: 'client',
            retentionTier: 'daily',
            fileCount: 3,
            totalBytes: 200,
            createdAt: '1732210000')
      ];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final width in [1180.0, 1360.0, 1600.0]) {
    testWidgets('dashboard optical tracks at $width px', (tester) async {
      tester.view.physicalSize = Size(width, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final bridge = _Workspace();
      bridge.pairedPeersNotifier.value = const [
        PairedPeerModel(
            deviceId: 'a',
            deviceName: 'Device A',
            osType: 'windows',
            online: true),
        PairedPeerModel(
            deviceId: 'b', deviceName: 'Device B', osType: 'android'),
        PairedPeerModel(
            deviceId: 'c', deviceName: 'Device C', osType: 'windows'),
      ];
      await tester.pumpWidget(MaterialApp(
          theme: buildLanVaultTheme(),
          home: Scaffold(
              body: DashboardScreen(
                  bridge: bridge,
                  onOpenPairing: () {},
                  onOpenBackup: () {},
                  onOpenVault: () {}))));
      await tester.pumpAndSettle();
      Rect rect(String label) => tester.getRect(find.text(label).first);
      void sameTrack(String a, String b) =>
          expect(rect(a).center.dy, closeTo(rect(b).center.dy, .5),
              reason: '$a / $b');
      // 按角色拆分后的光学轨道校验（见 docs/handoff/2026-12-13-UI-HANDOFF.md）：
      // 1) 同级分区标题跨列共水平中轴（剩余配额/我的设备、我的设备/全部、备份任务/存储池）；
      // 2) 同列分区标题左缘严格对齐（我的设备 与 存储池）；
      // 3) 对象行因引入前置设备/目录图标与常驻状态槽，名称相对分区标题有意错列形成父子层级，
      //    但同类对象行之间名称左缘对齐且纵向步距均匀（满足 ≥ 48px 触达高度并与摘要卡高度平衡）。
      sameTrack('剩余配额', '我的设备');
      sameTrack('我的设备', '全部');
      sameTrack('备份任务', '存储池');
      expect(rect('存储池').left, closeTo(rect('我的设备').left, .5));
      expect(rect('Device A').left, greaterThan(rect('我的设备').left));
      expect(rect('Device B').left, closeTo(rect('Device A').left, .5));
      expect(rect('Device C').left, closeTo(rect('Device A').left, .5));
      final step1 = rect('Device B').center.dy - rect('Device A').center.dy;
      final step2 = rect('Device C').center.dy - rect('Device B').center.dy;
      expect(step1, greaterThanOrEqualTo(48));
      expect(step2, closeTo(step1, .5));
      expect(rect('Design').left, greaterThan(rect('备份任务').left));
      expect(rect('Design archive').left,
          closeTo(rect('存储池').left + 6, .5));
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  for (final width in [360.0, 1024.0]) {
    testWidgets('Workspace detail and all backup sections at $width px',
        (tester) async {
      tester.view.physicalSize = Size(width, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final bridge = _Workspace();
      int vaultOpened = 0;
      Widget host(Widget page) =>
          MaterialApp(theme: buildLanVaultTheme(), home: Scaffold(body: page));
      await tester.pumpWidget(host(
          DashboardScreen(bridge: bridge, onOpenVault: () => vaultOpened++)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Design archive'));
      await tester.pumpAndSettle();
      expect(find.text('端到端加密'), findsOneWidget);
      await tester.ensureVisible(find.text('管理存储'));
      await tester.tap(find.text('管理存储'));
      await tester.pumpAndSettle();
      expect(vaultOpened, 1);
      final section = ValueNotifier<int>(0);
      addTearDown(section.dispose);
      await tester.pumpWidget(
          host(BackupScreen(bridge: bridge, subTabNotifier: section)));
      await tester.pumpAndSettle();
      const labels = ['备份任务', '历史版本', '设备组同步', '备份目录', '版本归档', '修复校验', '恢复记录'];
      for (var index = 0; index < labels.length; index++) {
        if (width < 840 && index > 0) {
          await tester.tap(find.text(labels[index - 1]).first);
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text(labels[index]).last);
          await tester.tap(find.text(labels[index]).last);
        } else {
          section.value = index;
        }
        await tester.pumpAndSettle();
        if (width >= 840) {
          expect(find.byType(NeuSegmentedControl<int>),
              [0, 1, 2, 4].contains(index) ? findsOneWidget : findsNothing);
        }
        if (index == 0 || index == 2 || (index == 1 && width < 840)) {
          final label = switch (index) {
            0 => width < 840 ? '新建任务' : '新建备份任务',
            1 => '浏览详情',
            _ => '登记本机镜像目录',
          };
          await tester.ensureVisible(find.text(label));
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
          expect(find.byType(NeuDialog), findsOneWidget);
          await tester.tap(find.byTooltip('关闭'));
          await tester.pumpAndSettle();
        }
        expect(section.value, index);
        expect(find.text(labels[index]), findsWidgets);
        expect(tester.takeException(), isNull);
      }
    });
  }
}
