import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:lanvault_app/bridge/lanvault_bridge.dart';
import 'package:lanvault_app/bridge/system_env_helper.dart';
import 'package:lanvault_app/features/backup/backup_screen.dart';
import 'package:lanvault_app/features/dashboard/dashboard_screen.dart';
import 'package:lanvault_app/features/library/library_screen.dart';
import 'package:lanvault_app/features/settings/settings_screen.dart';
import 'package:lanvault_app/features/snapshots/snapshots_screen.dart';
import 'package:lanvault_app/main.dart';
import 'package:lanvault_app/theme/appearance_controller.dart';
import 'package:lanvault_app/theme/nav_icons.dart';
import 'package:lanvault_app/theme/neu_theme.dart';
import 'package:lanvault_app/theme/theme_reveal.dart';
import 'package:lanvault_app/widgets/nav_rail_item.dart';
import 'package:lanvault_app/widgets/workspace_controls.dart';

/// 解析 SFNT（OTTO/TTF）字节流中的 OS/2 表 usWeightClass 字段，
/// 用于验证随包三档 WOFF2 字体确实具备三个真实字重（350 / 500 / 700）。
int _readSfntWeightClass(Uint8List sfnt) {
  final data = ByteData.sublistView(sfnt);
  final numTables = data.getUint16(4);
  for (var i = 0; i < numTables; i++) {
    final offset = 12 + i * 16;
    final tag = String.fromCharCodes(sfnt.sublist(offset, offset + 4));
    if (tag == 'OS/2') {
      final tableOffset = data.getUint32(offset + 8);
      return data.getUint16(tableOffset + 4);
    }
  }
  throw StateError('SFNT missing OS/2 table');
}

class _RedesignFfi implements LanVaultRustFfi {
  _RedesignFfi({
    this.serverRunning = true,
    this.ipv6Enabled = false,
    List<PairedPeerModel>? peers,
    List<SyncRuleModel>? rules,
    List<SnapshotSummaryModel>? snapshots,
  })  : peers = peers ??
            const <PairedPeerModel>[
              PairedPeerModel(
                deviceId: 'lv-01',
                deviceName: '工作室笔记本',
                osType: 'Windows',
                online: true,
                ip: '192.168.1.8',
                port: 7842,
              ),
              PairedPeerModel(
                deviceId: 'lv-02',
                deviceName: '客厅主机',
                osType: 'Windows',
                online: true,
                ip: '192.168.1.16',
                port: 7842,
              ),
              PairedPeerModel(
                deviceId: 'lv-03',
                deviceName: 'Pixel 9',
                osType: 'Android',
                online: false,
                ip: '192.168.1.12',
                port: 7842,
              ),
              PairedPeerModel(
                deviceId: 'lv-04',
                deviceName: '备用移动盘主机',
                osType: 'Windows',
                online: false,
                ip: '192.168.1.22',
                port: 7842,
              ),
            ],
        rules = rules ??
            <SyncRuleModel>[
              const SyncRuleModel(
                ruleId: 'rule-1',
                localDir: r'D:\照片\相机胶卷',
                targetVaultId: 'v-1',
                enabled: true,
                scheduleMode: 'realtime',
              ),
              const SyncRuleModel(
                ruleId: 'rule-2',
                localDir: r'E:\设计\项目文档',
                targetVaultId: 'v-2',
                enabled: true,
                scheduleMode: 'daily',
              ),
            ],
        snapshots = snapshots ??
            const <SnapshotSummaryModel>[
              SnapshotSummaryModel(
                snapshotId: 'snap-h1',
                vaultId: 'v-1',
                deviceId: 'lv-01',
                retentionTier: 'hourly',
                fileCount: 24,
                totalBytes: 120 * 1024 * 1024,
                createdAt: '1797118200',
              ),
              SnapshotSummaryModel(
                snapshotId: 'snap-d1',
                vaultId: 'v-1',
                deviceId: 'lv-01',
                retentionTier: 'daily',
                fileCount: 287,
                totalBytes: 745 * 1024 * 1024,
                createdAt: '1797114600',
              ),
              SnapshotSummaryModel(
                snapshotId: 'snap-w1',
                vaultId: 'v-2',
                deviceId: 'lv-01',
                retentionTier: 'weekly',
                fileCount: 109,
                totalBytes: 342 * 1024 * 1024,
                createdAt: '1797028200',
              ),
            ];

  bool serverRunning;
  bool ipv6Enabled;
  bool failScheduleUpdate = false;
  bool syncPaused = false;
  List<PairedPeerModel> peers;
  List<SyncRuleModel> rules;
  List<SnapshotSummaryModel> snapshots;
  final List<(String ruleId, String mode)> scheduleUpdates =
      <(String, String)>[];

  @override
  Future<SystemOverviewModel> getSystemOverview() async => SystemOverviewModel(
        serverRunning: serverRunning,
        serverPort: serverRunning ? 7842 : null,
        lanIp: '192.168.1.10',
        pairingPin: '123456',
        pairingQrUri: '',
        vaultUsedBytes: 48794000000,
        vaultQuotaBytes: 150 * 1024 * 1024 * 1024,
        vaultCount: 2,
        pairedPeerCount: peers.length,
        onlinePeerCount: peers.where((p) => p.online).length,
        syncRuleCount: rules.length,
        syncPaused: syncPaused,
        bitRotHealth: BitRotHealth.healthy,
        corruptedChunks: 0,
        recentActivities: const <RecentActivityModel>[
          RecentActivityModel(
            id: 'a-1',
            title: '相册备份完成',
            detail: '18 个文件已备份到家庭照片库',
            kind: 'backup',
            timestamp: '2026-12-12T22:35:00',
          ),
        ],
      );

  @override
  Future<List<VaultSummaryModel>> listVaults() async =>
      const <VaultSummaryModel>[
        VaultSummaryModel(
          vaultId: 'v-1',
          name: '家庭照片库',
          poolMode: 'single',
          quotaBytes: 107374182400,
          usedBytes: 37800000000,
          e2eeEnabled: true,
          volumes: <VaultVolumeModel>[
            VaultVolumeModel(
              volumeId: 'vol-1',
              mountPath: r'D:\Photos',
              role: 'primary',
              isOnline: true,
            ),
          ],
        ),
        VaultSummaryModel(
          vaultId: 'v-2',
          name: '工作项目',
          poolMode: 'single',
          quotaBytes: 53687091200,
          usedBytes: 10994000000,
          e2eeEnabled: true,
          volumes: <VaultVolumeModel>[
            VaultVolumeModel(
              volumeId: 'vol-2',
              mountPath: r'E:\Studio',
              role: 'primary',
              isOnline: true,
            ),
          ],
        ),
      ];

  @override
  Future<List<PairedPeerModel>> listPairedPeers() async => peers;

  @override
  Future<List<SyncRuleModel>> listSyncRules() async =>
      List<SyncRuleModel>.from(rules);

  @override
  Future<String> setSyncRuleSchedule({
    required String ruleId,
    required String scheduleMode,
  }) async {
    scheduleUpdates.add((ruleId, scheduleMode));
    if (failScheduleUpdate) {
      throw StateError('模拟计划更新失败');
    }
    rules = rules
        .map((r) => r.ruleId == ruleId
            ? SyncRuleModel(
                ruleId: r.ruleId,
                localDir: r.localDir,
                targetVaultId: r.targetVaultId,
                enabled: r.enabled,
                scheduleMode: scheduleMode,
              )
            : r)
        .toList();
    return scheduleMode;
  }

  @override
  Future<bool> getSyncPaused() async => syncPaused;

  @override
  Future<bool> setSyncPaused(bool paused) async {
    syncPaused = paused;
    return paused;
  }

  @override
  Future<BackupStorageConfigModel> getBackupStorageConfig() async =>
      const BackupStorageConfigModel(primaryDir: r'D:\EveryoneNAS_Vault');

  @override
  Future<List<SnapshotSummaryModel>> listSnapshots({String? vaultId}) async =>
      vaultId == null
          ? snapshots
          : snapshots.where((s) => s.vaultId == vaultId).toList();

  @override
  Future<List<DeviceGroupViewModel>> listDeviceGroups() async =>
      const <DeviceGroupViewModel>[];

  @override
  Future<List<GroupRuleViewModel>> listGroupRules({String? groupId}) async =>
      const <GroupRuleViewModel>[];

  @override
  Future<List<MirrorRootModel>> listMirrorRoots() async =>
      const <MirrorRootModel>[];

  @override
  Future<List<TransferHistoryModel>> listTransferHistory(
          {int limit = 50}) async =>
      const <TransferHistoryModel>[];

  @override
  Future<List<OutboxMessageViewModel>> listOutboxMessages({int? limit}) async =>
      const <OutboxMessageViewModel>[];

  @override
  Future<List<PendingPairRequestModel>> listPendingPairRequests() async =>
      const <PendingPairRequestModel>[];

  @override
  Future<LastServerConfig?> getLastServerConfig() async => null;

  @override
  Future<RoleMode> getRoleMode() async => RoleMode.dual;

  @override
  Future<bool> getAutoReconnect() async => true;

  @override
  Future<bool> getAutostartServer() async => true;

  @override
  Future<int?> autostartLocalServer() async => serverRunning ? 7842 : null;

  @override
  Future<bool> getDebugMode() async => false;

  @override
  Future<bool> getBitRotAutoScrub() async => true;

  @override
  Future<DualStackStatus> getDualStack() async => DualStackStatus(
        enabled: ipv6Enabled,
        active: false,
        ipv6Addresses: const <String>['2001:db8::7'],
      );

  @override
  Future<DualStackStatus> setDualStack(bool enabled) async {
    ipv6Enabled = enabled;
    return DualStackStatus(
      enabled: ipv6Enabled,
      active: false,
      ipv6Addresses: const <String>['2001:db8::7'],
    );
  }

  @override
  Future<PowerNetworkPolicyModel> getPowerNetworkPolicy() async =>
      const PowerNetworkPolicyModel(
        wifiOnly: true,
        allowedSsids: <String>[],
        requireCharging: false,
        maxKbps: 0,
      );

  @override
  Future<PairingInfoModel> getPairingInfo() async => PairingInfoModel(
        serverRunning: serverRunning,
        lanIp: '192.168.1.10',
        port: 7842,
        pairingPin: '123456',
        pairingQrUri: '',
      );

  @override
  Future<NetworkScanSnapshot> scanWindowsNetworks() async =>
      const NetworkScanSnapshot(
        hasWifiAdapter: false,
        isWiredEthernet: true,
        currentSsid: null,
        availableSsids: <String>[],
      );

  @override
  Future<Map<String, dynamic>> runSelfDiagnostics() async => <String, dynamic>{
        'server_running': serverRunning,
        'server_port': serverRunning ? 7842 : null,
      };

  @override
  Future<String?> getDebugLogPath() async => null;

  @override
  Future<List<DebugLogEntryModel>> getDebugLogs({int limit = 200}) async =>
      const <DebugLogEntryModel>[];

  @override
  Stream<SyncProgressEvent> subscribeSyncProgress() =>
      const Stream<SyncProgressEvent>.empty();

  @override
  Stream<DiscoveredPeer> startMdnsScan() =>
      const Stream<DiscoveredPeer>.empty();

  @override
  Future<void> updateDeviceEnvironment({
    required bool onWifi,
    String? currentSsid,
    required bool isCharging,
  }) async {}

  @override
  Future<void> reportClientLog({
    required String level,
    required String source,
    required String message,
    String? detail,
  }) async {}

  @override
  Future<Map<String, dynamic>> desktopCall(
    String method,
    Map<String, Object?> payload,
  ) =>
      throw UnsupportedError(method);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('all 3 bundled WOFF2 faces decode via Rust FFI with distinct weights',
      () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final weights = <int>[];
    for (final asset in NeuTokens.appFontAssets) {
      final data = await rootBundle.load(asset);
      final raw = await LanVaultBridge.decodeWoff2ToSfnt(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      expect(String.fromCharCodes(raw.sublist(0, 4)), 'OTTO',
          reason: '$asset must decode to valid CFF OpenType SFNT');
      weights.add(_readSfntWeightClass(raw));
    }
    expect(weights, <int>[350, 500, 700]);
    await loadBundledAppFonts();
  });

  test('24 linear SVG icons export valid markup and match bundled assets', () {
    expect(AppIconGlyph.values.length, 24);
    for (final glyph in AppIconGlyph.values) {
      final svg = AppSvgIcon.toSvg(glyph);
      expect(svg, contains('<svg xmlns="http://www.w3.org/2000/svg"'));
      expect(svg, contains('viewBox="0 0 20 20"'));
      expect(svg, contains('</svg>'));
      final file = File('assets/icons/${glyph.assetName}.svg');
      expect(file.existsSync(), isTrue,
          reason: 'Expected exported SVG file ${file.path}');
    }
  });

  testWidgets('sidebar hierarchy: thin non-focusable hints vs bold SVG items',
      (tester) async {
    tester.view.physicalSize = const Size(1360, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    final ffi = _RedesignFfi();
    final bridge = LanVaultBridge(rustFfi: ffi);
    addTearDown(bridge.dispose);
    final appearance = AppearanceController.memory(
      themeMode: ThemeModePreference.light,
    );
    addTearDown(appearance.dispose);

    await tester.pumpWidget(LanVaultApp(bridge: bridge, appearance: appearance));
    await tester.pumpAndSettle();

    for (final hint in <String>['互联', '数据', '应用']) {
      final hintFinder = find.text(hint);
      expect(hintFinder, findsOneWidget);
      final textWidget = tester.widget<Text>(hintFinder);
      expect(textWidget.style?.fontSize, lessThanOrEqualTo(12));
      expect(textWidget.style?.fontWeight, FontWeight.w400);
      expect(
        find.ancestor(of: hintFinder, matching: find.byType(ExcludeFocus)),
        findsWidgets,
      );
    }

    final hintLeft = tester.getRect(find.text('互联')).left;
    final devicesNav = find.byKey(const ValueKey<String>('nav-devices-0'));
    final devicesIcon = find.descendant(
      of: devicesNav,
      matching: find.byType(AppSvgIcon),
    );
    final devicesLabel = find.descendant(
      of: devicesNav,
      matching: find.text('设备'),
    );
    expect(devicesIcon, findsOneWidget);
    expect(devicesLabel, findsOneWidget);
    final labelStyle = tester.widget<Text>(devicesLabel).style;
    expect(labelStyle?.fontSize, 15);
    expect(labelStyle?.fontWeight, FontWeight.w700);

    final iconLeft = tester.getRect(devicesIcon).left;
    final labelLeft = tester.getRect(devicesLabel).left;
    expect(iconLeft, greaterThan(hintLeft));
    expect(labelLeft, greaterThan(iconLeft));

    for (final key in <String>[
      'nav-dashboard-0',
      'nav-transfer-0',
      'nav-devices-3',
      'nav-storage-0',
      'nav-backup-0',
      'nav-backup-1',
      'nav-library-0',
    ]) {
      final item = find.byKey(ValueKey<String>(key));
      final label = find.descendant(
        of: item,
        matching: find.byType(Text),
      );
      expect(tester.getRect(label.first).left, closeTo(labelLeft, 0.5),
          reason: '$key label should share vertical track with 设备');
    }
    expect(find.byType(NavRailItem), findsAtLeastNWidgets(9));
    expect(tester.takeException(), isNull);
  });

  testWidgets('library tab uses secondary rail sections and back returns',
      (tester) async {
    tester.view.physicalSize = const Size(1360, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    final ffi = _RedesignFfi();
    final bridge = LanVaultBridge(rustFfi: ffi);
    addTearDown(bridge.dispose);
    final appearance = AppearanceController.memory(
      themeMode: ThemeModePreference.light,
    );
    addTearDown(appearance.dispose);

    await tester.pumpWidget(LanVaultApp(bridge: bridge, appearance: appearance));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('nav-library-0')));
    await tester.pumpAndSettle();
    expect(find.byType(LibraryScreen), findsOneWidget);
    expect(
      tester.widget<LibraryScreen>(find.byType(LibraryScreen)).section,
      0,
    );
    for (var i = 0; i < sections.length; i++) {
      expect(find.byKey(ValueKey<String>('nav-library-$i')), findsOneWidget);
    }
    for (final group in <String>['文件与媒体', '协作与同步', '存储与运维']) {
      expect(find.text(group), findsOneWidget);
    }

    await tester.tap(find.byKey(const ValueKey<String>('nav-library-6')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<LibraryScreen>(find.byType(LibraryScreen)).section,
      6,
    );

    await tester.tap(find.textContaining('返回工作台').first);
    await tester.pumpAndSettle();
    expect(find.byType(LibraryScreen), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('nav-dashboard-0')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('search jumps into library section and passes file query',
      (tester) async {
    tester.view.physicalSize = const Size(1360, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    final ffi = _RedesignFfi();
    final bridge = LanVaultBridge(rustFfi: ffi);
    addTearDown(bridge.dispose);
    final appearance = AppearanceController.memory(
      themeMode: ThemeModePreference.light,
    );
    addTearDown(appearance.dispose);

    await tester.pumpWidget(LanVaultApp(bridge: bridge, appearance: appearance));
    await tester.pumpAndSettle();

    await tester.tap(find.text('搜索功能或设备'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(NeuDialog),
        matching: find.byType(TextField),
      ),
      '版本对比',
    );
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      tester.widget<LibraryScreen>(find.byType(LibraryScreen)).section,
      6,
    );

    await tester.tap(find.text('搜索功能或设备'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(NeuDialog),
        matching: find.byType(TextField),
      ),
      '项目',
    );
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    final library = tester.widget<LibraryScreen>(find.byType(LibraryScreen));
    expect(library.section, 0);
    expect(library.query, '项目');
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile opens library through directory dialog and popup menu',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    final ffi = _RedesignFfi();
    final bridge = LanVaultBridge(rustFfi: ffi);
    addTearDown(bridge.dispose);
    final appearance = AppearanceController.memory(
      themeMode: ThemeModePreference.light,
    );
    addTearDown(appearance.dispose);

    await tester.pumpWidget(LanVaultApp(bridge: bridge, appearance: appearance));
    await tester.pumpAndSettle();

    expect(find.text('文件中心'), findsNothing);
    await tester.tap(find.text('全部应用'));
    await tester.pumpAndSettle();
    expect(find.text('文件与应用中心'), findsOneWidget);
    await tester.tap(find.text('版本对比'));
    await tester.pumpAndSettle();
    expect(find.byType(LibraryScreen), findsOneWidget);
    expect(
      tester.widget<LibraryScreen>(find.byType(LibraryScreen)).section,
      6,
    );
    expect(find.byKey(const ValueKey<String>('workspace-rail')), findsNothing);
    expect(find.byTooltip('全部应用'), findsOneWidget);

    await tester.tap(find.byTooltip('全部应用'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文件中心').last, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(
      tester.widget<LibraryScreen>(find.byType(LibraryScreen)).section,
      0,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('search dialog syncs arrow-key highlight with Enter and Esc',
      (tester) async {
    tester.view.physicalSize = const Size(1360, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    final ffi = _RedesignFfi();
    final bridge = LanVaultBridge(rustFfi: ffi);
    addTearDown(bridge.dispose);
    final appearance = AppearanceController.memory(
      themeMode: ThemeModePreference.light,
    );
    addTearDown(appearance.dispose);

    await tester.pumpWidget(LanVaultApp(bridge: bridge, appearance: appearance));
    await tester.pumpAndSettle();

    await tester.tap(find.text('搜索功能或设备'));
    await tester.pumpAndSettle();
    expect(find.text('已配对设备'), findsOneWidget);
    expect(find.text('发给此设备'), findsWidgets);

    await tester.enterText(
      find.descendant(
        of: find.byType(NeuDialog),
        matching: find.byType(TextField),
      ),
      '工作室笔记本',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('发给此设备').first);
    await tester.pumpAndSettle();
    expect(find.text('已配对设备'), findsNothing);

    await tester.tap(find.text('搜索功能或设备'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('已配对设备'), findsNothing);

    await tester.tap(find.text('搜索功能或设备'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(NeuDialog),
        matching: find.byType(TextField),
      ),
      '存储',
    );
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('新建存储池'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'dashboard keeps peer status visible on hover and routes exact targets',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    final ffi = _RedesignFfi();
    final bridge = LanVaultBridge(rustFfi: ffi);
    addTearDown(bridge.dispose);
    await bridge.refreshPairedPeers();

    String? inspectedPeer;
    String? inspectedRule;
    int integrityOpened = 0;

    await tester.pumpWidget(MaterialApp(
      theme: buildLanVaultTheme(),
      home: Scaffold(
        body: DashboardScreen(
          bridge: bridge,
          onInspectPeer: (p) => inspectedPeer = p.deviceId,
          onInspectBackupRule: (id) => inspectedRule = id,
          onOpenIntegrityCheck: () => integrityOpened++,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('显示前 3 项'), findsOneWidget);
    expect(find.text('在线'), findsNWidgets(2));
    expect(find.text('离线'), findsOneWidget);

    final peerCenter = tester.getCenter(find.text('工作室笔记本'));
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: const Offset(10, 10));
    await pointer.moveTo(peerCenter);
    await tester.pumpAndSettle();
    expect(find.text('在线'), findsNWidgets(2));
    expect(find.text('发送'), findsOneWidget);
    await pointer.removePointer();

    await tester.tap(find.text('工作室笔记本'));
    await tester.pumpAndSettle();
    expect(inspectedPeer, 'lv-01');

    await tester.tap(find.text('相机胶卷'));
    await tester.pumpAndSettle();
    expect(inspectedRule, 'rule-1');

    await tester.ensureVisible(find.text('查看校验'));
    await tester.tap(find.text('查看校验'));
    await tester.pumpAndSettle();
    expect(integrityOpened, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('backup inline schedule trigger updates and rolls back on error',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    final ffi = _RedesignFfi();
    final bridge = LanVaultBridge(rustFfi: ffi);
    addTearDown(bridge.dispose);

    await tester.pumpWidget(MaterialApp(
      theme: buildLanVaultTheme(),
      home: Scaffold(body: BackupScreen(bridge: bridge)),
    ));
    await tester.pumpAndSettle();

    expect(find.byType(WorkspaceActionTrigger<String>), findsNWidgets(2));
    expect(find.text('实时 · 增量'), findsOneWidget);

    await tester.tap(find.text('实时 · 增量'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('手动').last);
    await tester.pumpAndSettle();
    expect(ffi.scheduleUpdates.last, ('rule-1', 'manual'));
    expect(find.text('手动'), findsOneWidget);

    ffi.failScheduleUpdate = true;
    await tester.tap(find.text('手动'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('实时 · 增量').last);
    await tester.pumpAndSettle();
    expect(find.text('手动'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('snapshots retention tier filter chips narrow and clear cleanly',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ffi = _RedesignFfi();
    final bridge = LanVaultBridge(rustFfi: ffi);
    addTearDown(bridge.dispose);

    await tester.pumpWidget(MaterialApp(
      theme: buildLanVaultTheme(),
      home: Scaffold(body: SnapshotsScreen(bridge: bridge)),
    ));
    await tester.pumpAndSettle();

    expect(find.text('每小时'), findsWidgets);
    expect(find.text('每日保留'), findsWidgets);
    expect(find.text('每周保留'), findsWidgets);

    await tester.tap(find.widgetWithText(WorkspaceFilterChip, '每周保留'));
    await tester.pumpAndSettle();
    expect(find.text('清除筛选'), findsOneWidget);
    expect(find.textContaining('109 个文件'), findsWidgets);

    await tester.tap(find.text('清除筛选'));
    await tester.pumpAndSettle();
    expect(find.text('清除筛选'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'settings service separates live status from IPv6 preference & skin market filters',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ffi = _RedesignFfi(serverRunning: true, ipv6Enabled: false);
    final bridge = LanVaultBridge(rustFfi: ffi);
    addTearDown(bridge.dispose);
    final appearance = AppearanceController.memory(
      themeMode: ThemeModePreference.light,
    );
    addTearDown(appearance.dispose);

    Widget wrapSettings(SettingsSection section) => AppearanceScope(
          notifier: appearance,
          child: MaterialApp(
            theme: appearance.themeData,
            home: ThemeRevealHost(
              child: Scaffold(
                body: SettingsScreen(
                  bridge: bridge,
                  initialSection: section,
                ),
              ),
            ),
          ),
        );

    await tester.pumpWidget(wrapSettings(SettingsSection.serviceDiag));
    await tester.pumpAndSettle();
    expect(find.textContaining('当前实际状态'), findsOneWidget);
    expect(find.text('IPv6 直连偏好'), findsOneWidget);

    await tester.tap(find.text('IPv6 直连偏好'));
    await tester.pumpAndSettle();
    expect(ffi.ipv6Enabled, isTrue);
    expect(find.textContaining('重启'), findsWidgets);

    await tester.pumpWidget(wrapSettings(SettingsSection.appearance));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更换皮肤'));
    await tester.pumpAndSettle();
    expect(find.text('恢复柔冰蓝'), findsNothing);
    expect(find.text('恢复默认皮肤'), findsOneWidget);
    await tester.tap(find.widgetWithText(WorkspaceFilterChip, '双色'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'responsive & accessibility smoke: large text, reduced motion, dark, skin, mobile',
      (tester) async {
    final ffi = _RedesignFfi();
    final bridge = LanVaultBridge(rustFfi: ffi);
    addTearDown(bridge.dispose);
    final appearance = AppearanceController.memory(
      themeMode: ThemeModePreference.dark,
      skinId: 'skin_terracotta',
    );
    addTearDown(appearance.dispose);

    tester.view.physicalSize = const Size(1360, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(
        size: Size(1360, 850),
        textScaler: TextScaler.linear(1.25),
        disableAnimations: true,
      ),
      child: LanVaultApp(bridge: bridge, appearance: appearance),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(390, 844);
    final mobileBridge = LanVaultBridge(rustFfi: ffi);
    addTearDown(mobileBridge.dispose);
    final mobileTheme = AppearanceController.memory(
      themeMode: ThemeModePreference.light,
    );
    addTearDown(mobileTheme.dispose);

    await tester
        .pumpWidget(LanVaultApp(bridge: mobileBridge, appearance: mobileTheme));
    await tester.pumpAndSettle();
    for (final label in <String>['总览', '设备', '传输', '存储', '备份']) {
      expect(find.text(label), findsWidgets);
    }
    expect(find.byType(AppSvgIcon), findsAtLeastNWidgets(5));
    expect(tester.takeException(), isNull);
  });
}
