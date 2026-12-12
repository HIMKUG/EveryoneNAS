import 'package:lanvault_app/features/library/workspace.dart';
import 'package:lanvault_app/features/library/files.dart';
import 'package:lanvault_app/features/library/library_screen.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:lanvault_app/bridge/lanvault_bridge.dart';
import 'package:lanvault_app/bridge/system_env_helper.dart';
import 'package:lanvault_app/features/intro/intro_film.dart';
import 'package:lanvault_app/main.dart';
import 'package:lanvault_app/theme/appearance_controller.dart';

import 'package:lanvault_app/theme/nav_icons.dart';
import 'package:lanvault_app/theme/neu_theme.dart';
import 'package:lanvault_app/theme/skins.dart';
import 'package:lanvault_app/widgets/workspace_controls.dart';

class _CaptureFfi implements LanVaultRustFfi {
  _CaptureFfi({
    this.serverRunning = true,
    this.ipv6Enabled = true,
    this.ipv6Active = false,
    List<SyncRuleModel>? syncRules,
    List<PairedPeerModel>? peers,
  })  : syncRules = syncRules ??
            <SyncRuleModel>[
              const SyncRuleModel(
                ruleId: 'x',
                localDir: r'D:\照片\相机胶卷',
                targetVaultId: '1',
                enabled: true,
                scheduleMode: 'realtime',
              ),
              const SyncRuleModel(
                ruleId: 'y',
                localDir: r'E:\设计\项目文档',
                targetVaultId: '2',
                enabled: true,
                scheduleMode: 'daily',
              ),
            ],
        peers = peers ??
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
                deviceId: 'lv-03',
                deviceName: '客厅主机',
                osType: 'Windows',
                online: true,
                ip: '192.168.1.16',
                port: 7842,
              ),
              PairedPeerModel(
                deviceId: 'lv-02',
                deviceName: 'Pixel 9',
                osType: 'Android',
                online: false,
                ip: '192.168.1.12',
                port: 7842,
              ),
            ];

  bool serverRunning;
  bool ipv6Enabled;
  bool ipv6Active;
  bool syncPaused = false;
  List<SyncRuleModel> syncRules;
  List<PairedPeerModel> peers;

  @override
  Future<Map<String, dynamic>> desktopCall(
    String method,
    Map<String, Object?> payload,
  ) async {
    if (method == 'request_control') {
      return <String, dynamic>{
        'session_id': 'sess-preview',
        'state': 'waiting_consent',
      };
    }
    throw UnsupportedError(method);
  }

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
        syncRuleCount: syncRules.length,
        syncPaused: syncPaused,
        dedupRatio: 0.0,
        compressionRatio: 1.0,
        bitRotHealth: BitRotHealth.healthy,
        corruptedChunks: 0,
        recentActivities: const <RecentActivityModel>[
          RecentActivityModel(
            id: '1',
            title: '相册备份完成',
            detail: '18 个文件已备份到家庭照片库',
            kind: 'backup',
            timestamp: '2026-12-12T22:35:00',
          ),
          RecentActivityModel(
            id: '2',
            title: '设备已连接',
            detail: '工作室笔记本',
            kind: 'device',
            timestamp: '2026-12-12T22:15:00',
          ),
        ],
      );

  @override
  Future<List<VaultSummaryModel>> listVaults() async =>
      const <VaultSummaryModel>[
        VaultSummaryModel(
          vaultId: '1',
          name: '家庭照片库',
          poolMode: 'single',
          quotaBytes: 107374182400,
          usedBytes: 37800000000,
          e2eeEnabled: true,
          volumes: <VaultVolumeModel>[
            VaultVolumeModel(
              volumeId: '1',
              mountPath: r'D:\Photos',
              role: 'primary',
              isOnline: true,
            ),
          ],
        ),
        VaultSummaryModel(
          vaultId: '2',
          name: '工作项目',
          poolMode: 'single',
          quotaBytes: 53687091200,
          usedBytes: 10994000000,
          e2eeEnabled: true,
          volumes: <VaultVolumeModel>[
            VaultVolumeModel(
              volumeId: '2',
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
  Future<List<SyncRuleModel>> listSyncRules() async => syncRules;

  @override
  Future<String> setSyncRuleSchedule({
    required String ruleId,
    required String scheduleMode,
  }) async {
    syncRules = syncRules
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
  Future<BackupStorageConfigModel> getBackupStorageConfig() async =>
      const BackupStorageConfigModel(primaryDir: r'D:\EveryoneNAS_Vault');

  @override
  Future<bool> getSyncPaused() async => syncPaused;

  @override
  Future<bool> setSyncPaused(bool paused) async {
    syncPaused = paused;
    return paused;
  }

  @override
  Future<List<SnapshotSummaryModel>> listSnapshots({String? vaultId}) async =>
      const <SnapshotSummaryModel>[
        SnapshotSummaryModel(
          snapshotId: 'f9af-5246',
          vaultId: '1',
          deviceId: 'lv-01',
          retentionTier: 'daily',
          fileCount: 287,
          totalBytes: 745329456,
          createdAt: '1797114600',
        ),
        SnapshotSummaryModel(
          snapshotId: 'fb6f-5c8a',
          vaultId: '2',
          deviceId: 'lv-01',
          retentionTier: 'weekly',
          fileCount: 109,
          totalBytes: 342109568,
          createdAt: '1797028200',
        ),
        SnapshotSummaryModel(
          snapshotId: 'a31c-91de',
          vaultId: '1',
          deviceId: 'lv-01',
          retentionTier: 'hourly',
          fileCount: 18,
          totalBytes: 94210560,
          createdAt: '1797118200',
        ),
      ];

  @override
  Future<List<TransferHistoryModel>> listTransferHistory(
          {int limit = 50}) async =>
      const <TransferHistoryModel>[
        TransferHistoryModel(
          id: 2,
          direction: 'received',
          kind: 'file',
          title: '工作室设计方案.pdf',
          subtitle: '已保存至 D:/Documents/工作室设计方案.pdf',
          peerName: 'lv-01',
          sizeBytes: 7645239,
          createdAtSecs: 1797114200,
        ),
        TransferHistoryModel(
          id: 1,
          direction: 'sent',
          kind: 'text',
          title: '本周的设计方案已整理完成',
          content: '本周的设计方案已整理完成。',
          subtitle: '',
          peerName: 'lv-01',
          sizeBytes: 26,
          createdAtSecs: 1797114000,
        ),
      ];

  @override
  Future<PowerNetworkPolicyModel> getPowerNetworkPolicy() async =>
      const PowerNetworkPolicyModel(
        wifiOnly: true,
        allowedSsids: <String>[],
        requireCharging: false,
        maxKbps: 0,
      );

  @override
  Future<bool> getAutoReconnect() async => true;

  @override
  Future<bool> getAutostartServer() async => true;

  @override
  Future<int?> autostartLocalServer() async => serverRunning ? 7842 : null;

  @override
  Future<RoleMode> getRoleMode() async => RoleMode.dual;

  @override
  Future<bool> getDebugMode() async => false;

  @override
  Future<bool> getBitRotAutoScrub() async => true;

  @override
  Future<DualStackStatus> getDualStack() async => DualStackStatus(
        enabled: ipv6Enabled,
        active: ipv6Active,
        ipv6Addresses: const <String>['2001:db8::10'],
      );

  @override
  Future<DualStackStatus> setDualStack(bool enabled) async {
    ipv6Enabled = enabled;
    return getDualStack();
  }

  @override
  Future<List<PendingPairRequestModel>> listPendingPairRequests() async =>
      const <PendingPairRequestModel>[];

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
  Future<NetworkScanSnapshot> scanWindowsNetworks() async =>
      const NetworkScanSnapshot(
        hasWifiAdapter: false,
        isWiredEthernet: true,
        currentSsid: null,
        availableSsids: <String>[],
      );

  @override
  Future<LastServerConfig?> getLastServerConfig() async => null;

  @override
  Future<Map<String, dynamic>> runSelfDiagnostics() async => <String, dynamic>{
        'server_running': serverRunning,
        'server_port': serverRunning ? 7842 : null,
      };

  @override
  Future<PairingInfoModel> getPairingInfo() async => PairingInfoModel(
        serverRunning: serverRunning,
        lanIp: '192.168.1.10',
        port: 7842,
        pairingPin: '123456',
        pairingQrUri: '',
      );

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
  Future<List<OutboxMessageViewModel>> listOutboxMessages({int? limit}) async =>
      const <OutboxMessageViewModel>[];

  @override
  Future<String?> getDebugLogPath() async => null;

  @override
  Future<List<DebugLogEntryModel>> getDebugLogs({int limit = 200}) async =>
      const <DebugLogEntryModel>[];

  @override
  Future<void> reportClientLog({
    required String level,
    required String source,
    required String message,
    String? detail,
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _GalleryLibrary extends Library {
  _GalleryLibrary(super.bridge) {
    loaded = true;
    files.addAll([
      const Entry('sample', '资料/产品设计记录.txt', 113, 1796112000000),
      const Entry('media', 'music.mp3', 15, 1796025600000),
    ]);
  }
  @override
  Future<void> refresh() async {}
}

void main() {
  testWidgets('capture full redesign gallery with real 3-weight bundled fonts',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final oldShadow = debugDisableShadows;
    debugDisableShadows = false;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      debugDisableShadows = oldShadow;
    });

    final outDir = Directory('../dist/EveryoneNAS-Audit-V2');
    if (!outDir.existsSync()) {
      outDir.createSync(recursive: true);
    }

    // 加载三档真实随包 WOFF2 字体（350 Normal / 500 Medium / 700 Bold）与 MaterialIcons
    await tester.runAsync(() async {
      await loadBundledAppFonts();
      final icons = FontLoader('MaterialIcons');
      icons.addFont(Future<ByteData>.value(
        ByteData.sublistView(
          File('build/unit_test_assets/fonts/MaterialIcons-Regular.otf')
              .readAsBytesSync(),
        ),
      ));
      await icons.load();
    });

    final key = GlobalKey();
    Future<void> snap(String name) async {
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('${outDir.path}/$name.png')
            .writeAsBytes(data!.buffer.asUint8List());
        image.dispose();
      });
    }

    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f.first);
      await tester.pumpAndSettle();
      await tester.tap(f.first);
      await tester.pumpAndSettle();
    }

    Future<void> nav(String value) =>
        tap(find.byKey(ValueKey<String>('nav-$value')));

    // 1. 桌面 1360x850 浅色全页面与交互态
    tester.view.physicalSize = const Size(1360, 850);
    tester.view.devicePixelRatio = 1;
    final ffi = _CaptureFfi();
    final bridge = LanVaultBridge(rustFfi: ffi);
    final theme =
        AppearanceController.memory(themeMode: ThemeModePreference.light);
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: LanVaultApp(bridge: bridge, appearance: theme),
    ));
    await tester.runAsync(
      () async => Future<void>.delayed(const Duration(milliseconds: 220)),
    );
    await snap('overview');

    if (const bool.fromEnvironment('AUDIT_VIDEO')) {
      final encoder = await tester.runAsync(() => Process.start('ffmpeg', [
            '-hide_banner',
            '-loglevel',
            'error',
            '-y',
            '-f',
            'rawvideo',
            '-pix_fmt',
            'rgba',
            '-s',
            '1020x638',
            '-r',
            '20',
            '-i',
            '-',
            '-c:v',
            'libx264',
            '-preset',
            'veryfast',
            '-crf',
            '17',
            '-pix_fmt',
            'yuv420p',
            '-movflags',
            '+faststart',
            '${outDir.path}/walkthrough.mp4'
          ]));
      if (encoder == null) throw StateError('无法启动视频编码器');
      encoder.stderr.listen(stderr.add);
      Future<void> record(Finder? target) async {
        if (target != null) {
          await tester.ensureVisible(target.first);
          await tester.tap(target.first);
        }
        for (var i = 0; i < 28; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(() async {
            final boundary =
                key.currentContext!.findRenderObject() as RenderRepaintBoundary;
            final frame = await boundary.toImage(pixelRatio: 0.75);
            final data = await frame.toByteData();
            frame.dispose();
            encoder.stdin.add(data!.buffer.asUint8List());
            await encoder.stdin.flush();
          });
        }
      }

      try {
        await record(null);
        for (final finder in [
          find.byKey(const ValueKey('nav-devices-0')),
          find.text('工作室笔记本'),
          find.byTooltip('关闭详情'),
          find.byKey(const ValueKey('nav-backup-0')),
          find.text('相机胶卷'),
          find.byTooltip('关闭详情'),
          find.byKey(const ValueKey('nav-backup-1')),
          find.byKey(const ValueKey('nav-storage-0')),
          find.text('家庭照片库'),
          find.byTooltip('关闭详情'),
          find.byKey(const ValueKey('nav-dashboard-0')),
        ]) {
          await record(finder);
        }
      } finally {
        await tester.runAsync(() async {
          await encoder.stdin.close();
          expect(await encoder.exitCode, 0);
        });
        await tester.pumpWidget(const SizedBox.shrink());
        theme.dispose();
      }
      return;
    }

    // 悬停设备行 + 指针光场（验证常驻在线态不被悬停动作覆盖）
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: const Offset(100, 180));
    await pointer.moveTo(tester.getCenter(find.text('工作室笔记本').first));
    await snap('overview-hover');
    await pointer.removePointer();

    // 暗色总览
    theme.setThemeMode(ThemeModePreference.dark);
    await snap('dark');

    // 自定义皮肤验证：赤陶纸（柔和纸白）与双色皮肤（鲜明对比）
    theme.setThemeMode(ThemeModePreference.light);
    theme.setSkinId('skin_terracotta');
    await snap('skin-terracotta');
    theme.setSkinId('skin_duo_01');
    await snap('skin-duo');
    theme.setSkinId(defaultSkinId);
    await tester.pumpAndSettle();

    // 设备、详情、设备组、添加设备、手动配对弹窗
    await nav('devices-0');
    await snap('devices');
    await tap(find.text('工作室笔记本'));
    await snap('peer');
    await tap(find.byTooltip('关闭详情'));
    await tap(find.text('设备组'));
    await snap('groups');
    await nav('devices-0');
    await tap(find.text('添加设备'));
    await snap('discover');
    await tap(find.text('手动连接'));
    await snap('pair');
    await tap(find.text('取消'));

    // 远程桌面与授权界面
    await nav('devices-3');
    await snap('desktop');
    await tap(find.text('申请连接'));
    await snap('consent');
    await tap(find.text('返回'));

    // 存储、新建存储池、存储池详情
    await nav('storage-0');
    await snap('storage');
    await tap(find.text('新建存储池'));
    await snap('new-pool');
    await tap(find.text('取消'));
    await tap(find.text('家庭照片库'));
    await snap('pool');
    await tap(find.byTooltip('关闭详情'));

    // 传输页
    await nav('transfer-0');
    await snap('transfer');

    // 备份页、行内计划下拉菜单、任务详情抽屉、新建任务、备份位置抽屉
    await nav('backup-0');
    await snap('backup');
    await tap(find.text('实时 · 增量'));
    await snap('backup-schedule-menu');
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tap(find.text('相机胶卷'));
    await snap('backup-rule-inspector');
    await tap(find.byTooltip('关闭详情'));
    await tap(find.text('新建备份任务'));
    await snap('new-backup');
    await tap(find.descendant(
      of: find.byType(NeuDialog),
      matching: find.byTooltip('关闭'),
    ));
    await tap(find.text('备份位置'));
    await snap('location');
    await tap(find.byTooltip('关闭详情'));

    // 历史版本 + 保留层级筛选
    await nav('backup-1');
    await snap('history');
    await tap(find.widgetWithText(WorkspaceFilterChip, '每周保留'));
    await snap('history-filtered');
    await tap(find.text('清除筛选'));

    // 设置：外观、皮肤市场、服务与诊断（暗色+浅色）
    await tap(find.text('设置'));
    await tap(find.text('外观与动效'));
    await snap('appearance');
    await tap(find.text('更换皮肤'));
    await snap('skin-market');
    await tap(find.descendant(
      of: find.byType(NeuDialog),
      matching: find.byTooltip('关闭'),
    ));
    await tap(find.text('服务与诊断').first);
    await snap('service');
    await tap(find.text('重启后台服务'));
    await snap('service-restart');
    await tap(find.text('取消'));
    await tap(find.text('查看调试日志'));
    await snap('service-logs');
    await tap(find.text('关闭'));
    for (final section in ['常规与节点', '备份与容灾', 'Web 访问与安全', '关于']) {
      await tap(find.text(section));
      await snap('settings-$section');
      if (section == '备份与容灾') {
        for (final field in ['上传限速', '主 / 备异盘存储目录']) {
          await tap(find.text(field));
          await snap(field == '上传限速' ? 'settings-speed' : 'settings-folders');
          await tap(find.text('取消'));
        }
      }
      if (section == 'Web 访问与安全') {
        for (final field in ['Web 访问密码保护', '主密钥加密备份']) {
          await tap(find.text(field));
          await snap('settings-$field');
          await tap(find.text('取消'));
        }
      }
    }

    // 暗色下的设备与备份页
    theme.setThemeMode(ThemeModePreference.dark);
    await tap(find.textContaining('返回工作台'));
    await nav('devices-0');
    await snap('dark-devices');
    await nav('backup-0');
    await snap('dark-backup');
    theme.setThemeMode(ThemeModePreference.light);
    await tester.pumpAndSettle();

    // 全局搜索命令面板
    await nav('dashboard-0');
    await tap(find.text('搜索功能或设备'));
    await snap('search');
    await tap(find.descendant(
      of: find.byType(NeuDialog),
      matching: find.byTooltip('关闭'),
    ));

    // 2. 窄窗 Windows 390x844
    tester.view.physicalSize = const Size(390, 844);
    await snap('narrow');

    // 3. 1.25x 大字号 + 停服务横幅验证（桌面 1360x850）
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(1360, 850);
    final stoppedFfi = _CaptureFfi(
        serverRunning: false, ipv6Enabled: false, ipv6Active: false);
    final stoppedBridge = LanVaultBridge(rustFfi: stoppedFfi);
    final stoppedTheme =
        AppearanceController.memory(themeMode: ThemeModePreference.light);
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: MediaQuery(
        data: const MediaQueryData(
          size: Size(1360, 850),
          textScaler: TextScaler.linear(1.25),
        ),
        child: LanVaultApp(bridge: stoppedBridge, appearance: stoppedTheme),
      ),
    ));
    await tester.runAsync(
      () async => Future<void>.delayed(const Duration(milliseconds: 220)),
    );
    await snap('large-text-stopped');
    await tester.pumpWidget(const SizedBox.shrink());
    stoppedTheme.dispose();

    // 4. Android 移动端 390x844
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(390, 844);
    final mobileTheme =
        AppearanceController.memory(themeMode: ThemeModePreference.light);
    final mobileBridge = LanVaultBridge(rustFfi: ffi);
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: LanVaultApp(bridge: mobileBridge, appearance: mobileTheme),
    ));
    await tester.runAsync(
      () async => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await snap('mobile');
    await tap(find.text('设备').last);
    await snap('mobile-devices');
    await tap(find.text('传输').last);
    await snap('mobile-transfer');
    await tap(find.text('存储').last);
    await snap('mobile-storage');
    await tap(find.text('备份').last);
    await snap('mobile-backup');
    await tester.pumpWidget(const SizedBox.shrink());
    mobileTheme.dispose();

    // 5. 日出片头落位帧
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    tester.view.physicalSize = const Size(1280, 720);
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme.themeData,
        home: const IntroFilmFrame(progress: .78),
      ),
    ));
    await tester.runAsync(
      () async => Future<void>.delayed(const Duration(milliseconds: 250)),
    );
    await snap('film');
    await tester.pumpWidget(const SizedBox.shrink());

    // 6. 真实三档字重 + 24 枚线性 SVG 图标 + 语义控件样本板（浅色 & 暗色）
    tester.view.physicalSize = const Size(1280, 820);
    for (final b in Brightness.values) {
      await tester.pumpWidget(RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildLanVaultTheme(brightness: b),
          home: Scaffold(
            body: Builder(builder: (ctx) {
              final t = Theme.of(ctx).textTheme;
              final n = NeuTheme.of(ctx);
              return Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 40, vertical: 30),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        const BrandLogoFull(height: 30),
                        const Spacer(),
                        Text(
                          '三档真实字重 · 24 枚线性 SVG · 语义控件样本（${b == Brightness.light ? '浅色' : '暗色'}）',
                          style: t.bodySmall,
                        ),
                      ],
                    ),
                    const Divider(height: 28),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Expanded(
                          flex: 52,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text('真实三档字重对比（随包 WOFF2 解码）',
                                  style: t.titleMedium),
                              const SizedBox(height: 12),
                              for (final (tag, w, size, sample) in [
                                (
                                  'Normal 350 · 分类提示 / 弱计数',
                                  FontWeight.w400,
                                  20.0,
                                  '互联  数据  显示前 3 项  192.168.1.10'
                                ),
                                (
                                  'Medium 500 · 正文 / 对象行 / 按钮',
                                  FontWeight.w500,
                                  20.0,
                                  '工作室笔记本  实时 · 增量  在线  家庭照片库'
                                ),
                                (
                                  'Bold 700 · 导航入口 / 标题 / 指标',
                                  FontWeight.w700,
                                  20.0,
                                  '总览  设备  备份  104.5 GB  我的空间'
                                ),
                              ]) ...[
                                Text(tag,
                                    style: t.labelSmall
                                        ?.copyWith(color: n.slateMuted)),
                                const SizedBox(height: 2),
                                Text(
                                  sample,
                                  style: TextStyle(
                                    fontFamily: NeuTokens.appFontFamily,
                                    fontSize: size,
                                    fontWeight: w,
                                    color: n.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 12),
                              ],
                              const Divider(height: 20),
                              Text('控件职责分层', style: t.titleMedium),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 10,
                                runSpacing: 10,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: <Widget>[
                                  NeuButton(
                                      label: '主动作',
                                      tone: NeuButtonTone.primary,
                                      onPressed: () {}),
                                  NeuButton(label: '描边次动作', onPressed: () {}),
                                  WorkspaceActionTrigger<String>(
                                    value: 'r',
                                    label: '实时 · 增量',
                                    choices: const [
                                      WorkspaceMenuChoice(
                                          value: 'r', label: '实时 · 增量'),
                                      WorkspaceMenuChoice(
                                          value: 'd', label: '每日 · 增量'),
                                    ],
                                    onSelected: (_) {},
                                  ),
                                  WorkspaceLinkAction(
                                      label: '查看全部', onPressed: () {}),
                                  WorkspaceFilterChip(
                                    label: '每周保留',
                                    selected: true,
                                    onTap: () {},
                                  ),
                                  const NeuStatusBadge(
                                      label: '在线', tone: NeuStatusTone.healthy),
                                  const NeuStatusBadge(
                                      label: '需处理',
                                      tone: NeuStatusTone.warning),
                                ],
                              ),
                              const SizedBox(height: 14),
                              const WorkspaceStatusBanner(
                                tone: NeuStatusTone.warning,
                                title: '实时状态与保存偏好分离',
                                message: '修改 IPv6 偏好后需重启后台服务生效。',
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 32),
                        Expanded(
                          flex: 48,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text('24 枚统一线性 SVG 图标（20×20 / 圆端描边）',
                                  style: t.titleMedium),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: <Widget>[
                                  for (final (idx, glyph)
                                      in AppIconGlyph.values.indexed)
                                    Container(
                                      width: 132,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: idx < 4
                                            ? n.insetSurface
                                            : n.surface,
                                        borderRadius: const BorderRadius.all(
                                            Radius.circular(8)),
                                        border:
                                            Border.all(color: n.hairlineBorder),
                                      ),
                                      child: Row(
                                        children: <Widget>[
                                          AppSvgIcon(
                                            glyph,
                                            size: 17,
                                            active: idx < 4,
                                            color: idx < 4
                                                ? n.textPrimary
                                                : n.textSecondary,
                                          ),
                                          const SizedBox(width: 7),
                                          Expanded(
                                            child: Text(
                                              glyph.assetName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: t.labelSmall,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }),
          ),
        ),
      ));
      await snap('controls-${b.name}');
      await tester.pumpWidget(const SizedBox.shrink());
    }

    final galleryBridge = LanVaultBridge(rustFfi: _CaptureFfi());
    final library = _GalleryLibrary(galleryBridge);
    for (final width in [1280, 360]) {
      tester.view.physicalSize = Size(width.toDouble(), 840);
      for (var i = 0; i < sections.length; i++) {
        await tester.pumpWidget(RepaintBoundary(
            key: key,
            child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: buildLanVaultTheme(),
                home: MediaQuery(
                    data: MediaQueryData(
                        size: Size(width.toDouble(), 840),
                        textScaler: TextScaler.linear(width == 360 ? 1.25 : 1)),
                    child: LibraryScreen(
                        key: ValueKey(i), library: library, section: i)))));
        await snap('library-$width-$i');
        if (i == 0) {
          await tap(find.byTooltip('更多操作'));
          await snap('library-$width-actions');
          await tap(find.text('文件信息'));
          await snap('library-$width-info');
          await tap(find.text('关闭'));
          await tap(find.byTooltip('更多操作'));
          await tap(find.text('重命名'));
          await snap('library-$width-rename');
          await tap(find.text('取消'));
        }
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
    library.dispose();
    galleryBridge.dispose();
    theme.dispose();
  }, timeout: const Timeout(Duration(minutes: 4)));
}
