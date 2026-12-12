import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lanvault_app/bridge/lanvault_bridge.dart';
import 'package:lanvault_app/features/intro/intro_policy.dart';
import 'package:lanvault_app/features/settings/settings_screen.dart';
import 'package:lanvault_app/theme/appearance_controller.dart';
import 'package:lanvault_app/theme/neu_theme.dart';

class _MemoryPolicy extends IntroPolicy {
  @override
  IntroPlayback mode = IntroPlayback.firstFive;

  @override
  Future<void> setMode(IntroPlayback next) async {
    mode = next;
    notifyListeners();
  }
}

class _SettingsBridge extends Fake implements LanVaultBridge {
  @override
  Future<RoleMode> getRoleMode() async => RoleMode.dual;
  @override
  Future<bool> getAutoReconnect() async => true;
  @override
  Future<bool> getAutostartServer() async => true;
  @override
  Future<bool> getBitRotAutoScrub() async => true;
  @override
  Future<bool> getDebugMode() async => false;
  @override
  Future<LastServerConfig?> getLastServerConfig() async => null;
  @override
  Future<DualStackStatus> getDualStack() async =>
      const DualStackStatus(enabled: true, active: false, ipv6Addresses: []);
  @override
  Future<BackupStorageConfigModel> getBackupStorageConfig() async =>
      const BackupStorageConfigModel(primaryDir: 'D:/data');
  @override
  Future<PowerNetworkPolicyModel> getPowerNetworkPolicy() async =>
      const PowerNetworkPolicyModel(
          wifiOnly: false,
          allowedSsids: [],
          requireCharging: false,
          maxKbps: 0);
  @override
  Future<SystemOverviewModel> getSystemOverview() async =>
      const SystemOverviewModel(
          serverRunning: false,
          serverPort: null,
          lanIp: '192.0.2.1',
          pairingPin: '',
          pairingQrUri: '',
          vaultUsedBytes: 0,
          vaultQuotaBytes: 0,
          vaultCount: 0,
          pairedPeerCount: 0,
          onlinePeerCount: 0,
          syncRuleCount: 0,
          bitRotHealth: BitRotHealth.unknown,
          corruptedChunks: 0,
          recentActivities: []);
  @override
  Future<List<DebugLogEntryModel>> getDebugLogs({int limit = 200}) async =>
      const [
        DebugLogEntryModel(
            seq: 1,
            timestampMs: 0,
            level: 'INFO',
            source: 'network',
            message: 'connected'),
        DebugLogEntryModel(
            seq: 2,
            timestampMs: 1,
            level: 'WARN',
            source: 'network',
            message: 'timeout'),
      ];
}

void main() {
  for (final width in [360.0, 1280.0]) {
    testWidgets('Settings sections, intro controls and dialogs at width $width',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 760);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final bridge = _SettingsBridge();
      final policy = _MemoryPolicy();
      final appearance = AppearanceController.memory(observeSystem: false);
      addTearDown(appearance.dispose);
      addTearDown(policy.dispose);
      Future<void> open(SettingsSection section) async {
        await tester.pumpWidget(AppearanceScope(
            notifier: appearance,
            child: MaterialApp(
              theme: buildLanVaultTheme(),
              home: Scaffold(
                  body: SettingsScreen(
                      bridge: bridge,
                      initialSection: section,
                      introPolicy: policy)),
            )));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('settings-rail')), findsNothing);
        expect(find.text(section.label), findsOneWidget);
        expect(find.textContaining('部分配置读取失败'), findsNothing);
        expect(tester.takeException(), isNull);
      }

      Future<void> tap(String text) async {
        final target = find.text(text).last;
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await open(SettingsSection.appearance);
      await tap('不播放');
      expect(policy.mode, IntroPlayback.never);
      await tap('每次播放');
      expect(policy.mode, IntroPlayback.always);
      await tap('前 5 次');
      expect(policy.mode, IntroPlayback.firstFive);
      await tap('更换皮肤');
      expect(find.text('嫩菊'), findsOneWidget);
      await tester.enterText(find.byType(EditableText), '鹅黄');
      await tester.pumpAndSettle();
      expect(find.text('嫩菊'), findsNothing);
      await tester.tap(find.byTooltip('清空搜索'));
      await tester.pumpAndSettle();
      expect(find.text('嫩菊'), findsOneWidget);
      await tap('完成');
      await open(SettingsSection.general);
      await tap('节点运行模式');
      await tap('双端模式');
      await open(SettingsSection.backup);
      await tap('上传限速');
      await tap('5 MB/s');
      expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .controller
              .text,
          '5120');
      await tap('取消');
      await tap('主 / 备异盘存储目录');
      expect(find.byType(EditableText), findsNWidgets(2));
      await tap('取消');
      await open(SettingsSection.webSecurity);
      await tap('Web 访问密码保护');
      expect(find.text('管理密码'), findsOneWidget);
      await tap('取消');
      await tap('主密钥加密备份');
      await tap('取消');
      await open(SettingsSection.serviceDiag);
      await tap('重启后台服务');
      expect(find.text('重启后台服务？'), findsOneWidget);
      await tap('取消');
      await tap('查看调试日志');
      await tap('警告与错误');
      expect(find.text('connected'), findsNothing);
      expect(find.text('timeout'), findsOneWidget);
      await tap('清空日志');
      expect(find.text('清空全部日志？'), findsOneWidget);
      await tap('取消');
      expect(find.text('timeout'), findsOneWidget);
      await tap('关闭');
      await open(SettingsSection.about);
      await tester.pump(const Duration(milliseconds: 400));
    });
  }
}
