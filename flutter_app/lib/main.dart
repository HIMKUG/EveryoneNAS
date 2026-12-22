import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'bridge/lanvault_bridge.dart';
import 'bridge/window_chrome.dart';
import 'features/backup/backup_screen.dart';
import 'features/library/workspace.dart';
import 'features/library/library_screen.dart';
import 'features/clipboard/clipboard_screen.dart';
import 'features/dashboard/dashboard_screen.dart';
import 'features/intro/intro_policy.dart';
import 'features/intro/intro_film.dart';
import 'features/pairing/pairing_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/vault/vault_screen.dart';
import 'theme/neu_theme.dart';
import 'theme/nav_icons.dart';
import 'theme/brand_mark.dart';
import 'theme/workspace_light.dart';
import 'theme/neu_toast.dart';
import 'theme/appearance_controller.dart';
import 'theme/motion_slide.dart';
import 'theme/theme_reveal.dart';
import 'widgets/nav_rail_item.dart';
import 'widgets/windows_title_bar.dart';
import 'widgets/workspace_controls.dart';

part 'widgets/workspace_navigation.dart';

bool _isReportingError = false;
bool _bundledFontLoaded = false;

Future<void> loadBundledAppFonts() async {
  if (_bundledFontLoaded) return;
  try {
    // 并行解码 Normal(350) / Medium(500) / Bold(700) 三份 WOFF2 并注册到同一家族，
    // 使 Skia 按真实 OS/2 字重精确匹配分类提示、正文与粗体导航/标题，避免伪粗体或全等字重。
    final decoded = await Future.wait<Uint8List>(
      NeuTokens.appFontAssets.map((asset) async {
        final woff2 = await rootBundle.load(asset);
        return LanVaultBridge.decodeWoff2ToSfnt(
          woff2.buffer.asUint8List(woff2.offsetInBytes, woff2.lengthInBytes),
        );
      }),
    );
    final loader = FontLoader(NeuTokens.appFontFamily);
    var loadedCount = 0;
    for (final sfnt in decoded) {
      if (sfnt.isNotEmpty) {
        loader.addFont(Future<ByteData>.value(ByteData.sublistView(sfnt)));
        loadedCount++;
      }
    }
    if (loadedCount == 0) return;
    await loader.load();
    _bundledFontLoaded = true;
  } catch (error) {
    debugPrint('${NeuTokens.appFontFamily} WOFF2 font load skipped: $error');
  }
}

void _safeReportUnhandledError(
  LanVaultBridge? bridge, {
  required String level,
  required String source,
  required String message,
  String? detail,
}) {
  if (bridge == null || _isReportingError) return;
  _isReportingError = true;
  unawaited(
    bridge
        .reportClientLog(
          level: level,
          source: source,
          message: message,
          detail: detail,
        )
        .catchError((Object _) {})
        .whenComplete(() {
      _isReportingError = false;
    }),
  );
}

void main() {
  LanVaultBridge? appBridge;

  runZonedGuarded<void>(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      LicenseRegistry.addLicense(() async* {
        yield LicenseEntryWithLineBreaks(
          const [
            'Source Han Sans SC Normal',
            'Source Han Sans Old Style Medium',
            'Source Han Sans Old Style Bold',
          ],
          await rootBundle.loadString('assets/fonts/OFL.txt'),
        );
      });
      final intro = IntroPolicy.instance.beginLaunch();
      final bridge = LanVaultBridge();
      appBridge = bridge;

      FlutterError.onError = (FlutterErrorDetails details) {
        FlutterError.presentError(details);
        _safeReportUnhandledError(
          bridge,
          level: 'ERROR',
          source: 'flutter.framework',
          message: details.exceptionAsString(),
          detail: details.stack?.toString(),
        );
      };

      PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
        _safeReportUnhandledError(
          bridge,
          level: 'FATAL',
          source: 'flutter.platform',
          message: error.toString(),
          detail: stack.toString(),
        );
        return true;
      };

      await loadBundledAppFonts().timeout(
        const Duration(seconds: 6),
        onTimeout: () {},
      );
      final appearance = await AppearanceController.preload().timeout(
        const Duration(milliseconds: 300),
        onTimeout: () => AppearanceController.memory(observeSystem: false),
      );
      appearance.resumeSystemObservation();
      runApp(LanVaultApp(
          bridge: bridge, appearance: appearance, showIntro: await intro));
    },
    (Object error, StackTrace stack) {
      debugPrint('EveryoneNAS ZoneError: $error\n$stack');
      _safeReportUnhandledError(
        appBridge,
        level: 'FATAL',
        source: 'flutter.zone',
        message: error.toString(),
        detail: stack.toString(),
      );
    },
  );
}

class LanVaultApp extends StatefulWidget {
  const LanVaultApp({
    super.key,
    required this.bridge,
    this.appearance,
    this.showIntro = false,
  });

  final LanVaultBridge bridge;
  final AppearanceController? appearance;
  final bool showIntro;

  @override
  State<LanVaultApp> createState() => _LanVaultAppState();
}

class _LanVaultAppState extends State<LanVaultApp> {
  late bool _showIntro = widget.showIntro;
  late final _launch = ValueNotifier<double>(_showIntro ? 0.0 : 1.0);
  final _brandTarget = GlobalKey(debugLabel: 'workspace-brand-target');
  late final AppearanceController _appearance =
      widget.appearance ?? AppearanceController();
  bool? _lastChromeDark;
  Color? _lastChromeSurface;

  @override
  void dispose() {
    _launch.dispose();
    if (widget.appearance == null) {
      _appearance.dispose();
    }
    widget.bridge.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _appearance,
      builder: (context, _) {
        final theme = _appearance.themeData;
        unawaited(_applySystemChrome(theme));
        return ThemeRevealHost(
          child: AppearanceScope(
            notifier: _appearance,
            child: MaterialApp(
              title: 'EveryoneNAS',
              debugShowCheckedModeBanner: false,
              theme: theme,
              themeMode: ThemeMode.light,
              // Theme switches are painted atomically. Letting MaterialApp
              // lerp light <-> dark produced a visible grey midpoint frame on
              // Windows; ThemeRevealHost now supplies the whole transition.
              themeAnimationDuration: Duration.zero,
              scrollBehavior:
                  const MaterialScrollBehavior().copyWith(scrollbars: false),
              home: BrandLanding(
                  target: _showIntro ? _brandTarget : null,
                  launch: _launch,
                  child: LanVaultShell(bridge: widget.bridge)),
              builder: (context, child) => Stack(
                fit: StackFit.expand,
                children: [
                  WorkspaceLight(
                      launch: _launch,
                      child: ExcludeSemantics(
                          excluding: _showIntro,
                          child: ExcludeFocus(
                              excluding: _showIntro,
                              child: IgnorePointer(
                                  ignoring: _showIntro, child: child)))),
                  if (_showIntro)
                    IntroFilm(
                        landing: _brandTarget,
                        onProgress: (t) => _launch.value = t,
                        onFinished: () {
                          if (!mounted) return;
                          _launch.value = 1;
                          setState(() => _showIntro = false);
                        }),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _applySystemChrome(ThemeData theme) async {
    final neu = theme.extension<NeuTheme>();
    if (neu == null) {
      return;
    }
    final dark = neu.isDark;
    if (_lastChromeDark == dark && _lastChromeSurface == neu.surface) {
      return;
    }
    _lastChromeDark = dark;
    _lastChromeSurface = neu.surface;
    if (Platform.isAndroid) {
      SystemChrome.setSystemUIOverlayStyle(
        SystemUiOverlayStyle(
          statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: neu.surface,
          systemNavigationBarIconBrightness:
              dark ? Brightness.light : Brightness.dark,
        ),
      );
    }
    if (Platform.isWindows) {
      unawaited(WindowChrome.setDarkMode(dark));
    }
  }
}

/// 顶层工作区标签索引：
/// - 桌面宽屏通顶侧栏按「总览 / 互联（设备、传输、远程桌面）/ 数据（存储、备份、历史版本）/ 应用（文件与应用）」组织主导航，
///   底部附服务状态脚标与独立设置目录（含返回工作台）；「文件与应用」与「设置」进入二级目录侧栏；
/// - 移动端与窄窗保留 5 项底部主导航（总览 / 设备 / 备份 / 存储 / 传输），顶部提供全局搜索、日夜切换与设置入口；
/// - 细分功能（设备组、添加设备、备份位置、恢复记录等）在各自工作区内以分段或侧滑抽屉展开。
enum _ShellTab {
  dashboard,
  devices,
  backup,
  storage,
  transfer,
  library,
  settings,
}

class _NavItem {
  const _NavItem({
    required this.tab,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.glyph,
  });

  final _ShellTab tab;
  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final AppIconGlyph glyph;
}

class LanVaultShell extends StatefulWidget {
  const LanVaultShell({super.key, required this.bridge});

  final LanVaultBridge bridge;

  @override
  State<LanVaultShell> createState() => _LanVaultShellState();
}

class _LanVaultShellState extends State<LanVaultShell> {
  late Library _library;
  Future<void> _shareFromSystem(String? path) async {
    if (path == null || path.isEmpty || !mounted) return;
    try {
      final peers = await widget.bridge.refreshPairedPeers();
      if (!mounted) return;
      if (peers.isEmpty) {
        _openDeviceManager();
        NeuToast.info(context, '请先配对接收设备');
        return;
      }
      final target = await showNeuDialog<PairedPeerModel>(
        context: context,
        builder: (c) => NeuDialog(
          title: '发送到设备',
          subtitle: '选择要接收此文件的已配对设备',
          maxWidth: 460,
          actions: <Widget>[
            NeuButton(
              label: '取消',
              onPressed: () => Navigator.of(c).pop(),
            ),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              NeuCard(
                inset: true,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: <Widget>[
                    AppSvgIcon(
                      AppIconGlyph.folder,
                      size: 16,
                      color: NeuTheme.of(c).textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Tooltip(
                        message: path,
                        child: Text(
                          path,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(c).textTheme.bodySmall,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 300),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      for (var i = 0; i < peers.length; i++)
                        WorkspaceObjectRow(
                          title: peers[i].displayLabel,
                          subtitle: peers[i].ip == null
                              ? peers[i].osType
                              : '${peers[i].osType} · ${formatEndpoint(peers[i].ip!, peers[i].port)}',
                          status: NeuStatusBadge(
                            label: peers[i].presenceLabel,
                            tone: peers[i].online
                                ? NeuStatusTone.healthy
                                : NeuStatusTone.neutral,
                          ),
                          showChevron: true,
                          showDivider: i < peers.length - 1,
                          onTap: () => Navigator.of(c).pop(peers[i]),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      if (target == null || !mounted) return;
      await widget.bridge.enqueueMessageFile(
          targetDeviceIds: [target.deviceId], filePath: path);
      if (!mounted) return;
      widget.bridge.selectPeer(target.deviceId);
      _selectTab(_ShellTab.transfer);
    } catch (e) {
      if (mounted) NeuToast.error(context, LanVaultBridge.formatUserError(e));
    }
  }

  Future<void> _listenToSystemShares() async {
    native.setMethodCallHandler((call) async {
      if (call.method == 'sharedFile') {
        await _shareFromSystem(call.arguments as String?);
      }
    });
    try {
      await _shareFromSystem(
          await native.invokeMethod<String>('pendingShared'));
    } on MissingPluginException {
      // Test hosts and earlier runners have no shell integration.
    }
  }

  void _openLibrary(int section, {String query = ''}) {
    _libraryQuery.value = query;
    _librarySection.value = section;
    _selectTab(_ShellTab.library);
  }

  static const List<_NavItem> _desktopDestinations = <_NavItem>[
    _NavItem(
      tab: _ShellTab.dashboard,
      label: '总览',
      icon: Icons.home_outlined,
      selectedIcon: Icons.home_rounded,
      glyph: AppIconGlyph.overview,
    ),
    _NavItem(
      tab: _ShellTab.devices,
      label: '设备',
      icon: Icons.devices_outlined,
      selectedIcon: Icons.devices_rounded,
      glyph: AppIconGlyph.devices,
    ),
    _NavItem(
      tab: _ShellTab.backup,
      label: '备份',
      icon: Icons.cloud_sync_outlined,
      selectedIcon: Icons.cloud_sync_rounded,
      glyph: AppIconGlyph.backup,
    ),
    _NavItem(
      tab: _ShellTab.storage,
      label: '存储',
      icon: Icons.layers_outlined,
      selectedIcon: Icons.layers_rounded,
      glyph: AppIconGlyph.storage,
    ),
    _NavItem(
      tab: _ShellTab.transfer,
      label: '传输',
      icon: Icons.chat_bubble_outline_rounded,
      selectedIcon: Icons.chat_bubble_rounded,
      glyph: AppIconGlyph.transfer,
    ),
    _NavItem(
      tab: _ShellTab.library,
      label: '文件与应用',
      icon: Icons.folder_outlined,
      selectedIcon: Icons.folder_rounded,
      glyph: AppIconGlyph.folder,
    ),
    _NavItem(
      tab: _ShellTab.settings,
      label: '设置',
      icon: Icons.settings_outlined,
      selectedIcon: Icons.settings_rounded,
      glyph: AppIconGlyph.settings,
    ),
  ];

  static final List<_NavItem> _mobileDestinations = _desktopDestinations
      .where((item) =>
          item.tab != _ShellTab.settings && item.tab != _ShellTab.library)
      .toList(growable: false);

  final GlobalKey _pagesStackKey = GlobalKey();
  final _deviceSection = ValueNotifier<int>(0);
  final _inspectPeerId = ValueNotifier<String?>(null);
  final _inspectBackupRuleId = ValueNotifier<String?>(null);
  final _settingsSection =
      ValueNotifier<SettingsSection>(SettingsSection.general);
  final ValueNotifier<int> _backupSubTabNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> _librarySection = ValueNotifier<int>(0);
  final ValueNotifier<String> _libraryQuery = ValueNotifier<String>('');
  final ValueNotifier<bool> _composerVisibleNotifier =
      ValueNotifier<bool>(true);
  final _roleMode = ValueNotifier<RoleMode>(RoleMode.dual);
  late List<Widget> _pages;
  _ShellTab _selectedTab = _ShellTab.dashboard;
  _ShellTab _lastPrimaryTab = _ShellTab.dashboard;

  static bool _isSecondaryTab(_ShellTab tab) =>
      tab == _ShellTab.settings || tab == _ShellTab.library;
  String? _activePairDialogRequestId;
  final Set<String> _handledPairRequestIds = <String>{};

  void _openDeviceManager() {
    _deviceSection.value = 0;
    _selectTab(_ShellTab.devices);
  }

  void _inspectPeerById(String deviceId) {
    _deviceSection.value = 0;
    _inspectPeerId.value = null;
    _inspectPeerId.value = deviceId;
    _selectTab(_ShellTab.devices);
  }

  void _inspectBackupRuleById(String ruleId) {
    _backupSubTabNotifier.value = 0;
    _inspectBackupRuleId.value = null;
    _inspectBackupRuleId.value = ruleId;
    _selectTab(_ShellTab.backup);
  }

  List<Widget> _buildPages(LanVaultBridge bridge) {
    return <Widget>[
      DashboardScreen(
        bridge: bridge,
        onOpenLibrary: (section) => _openLibrary(section),
        onOpenSnapshots: () {
          _backupSubTabNotifier.value = 1;
          _selectTab(_ShellTab.backup);
        },
        onOpenBackup: () => _navigate(_ShellTab.backup, 0),
        onInspectBackupRule: _inspectBackupRuleById,
        onOpenIntegrityCheck: () => _navigate(_ShellTab.backup, 5),
        onOpenTransfer: () => _selectTab(_ShellTab.transfer),
        onOpenVault: () => _selectTab(_ShellTab.storage),
        onOpenPairing: _openDeviceManager,
        onInspectPeer: (peer) => _inspectPeerById(peer.deviceId),
        onAddDevice: () => _navigate(_ShellTab.devices, 1),
        onOpenTransferTo: (peer) {
          bridge.selectPeer(peer.deviceId);
          _selectTab(_ShellTab.transfer);
        },
        onOpenSettings: _openSettings,
        onOpenServiceSettings: () =>
            _navigate(_ShellTab.settings, SettingsSection.serviceDiag.index),
      ),
      ValueListenableBuilder<int>(
        valueListenable: _deviceSection,
        builder: (context, section, _) => PairingScreen(
          bridge: bridge,
          section: section,
          inspectPeerIdNotifier: _inspectPeerId,
          onSectionChanged: (index) => _deviceSection.value = index,
          onSend: (peer) {
            bridge.selectPeer(peer.deviceId);
            _selectTab(_ShellTab.transfer);
          },
        ),
      ),
      BackupScreen(
        bridge: bridge,
        subTabNotifier: _backupSubTabNotifier,
        inspectRuleIdNotifier: _inspectBackupRuleId,
      ),
      VaultScreen(
        bridge: bridge,
        onOpenSettings: _openSettings,
        onOpenServiceSettings: () =>
            _navigate(_ShellTab.settings, SettingsSection.serviceDiag.index),
      ),
      ClipboardScreen(
        bridge: bridge,
        onOpenDeviceManager: _openDeviceManager,
        composerVisible: _composerVisibleNotifier,
      ),
      ValueListenableBuilder<String>(
        valueListenable: _libraryQuery,
        builder: (context, query, _) => ValueListenableBuilder<int>(
          valueListenable: _librarySection,
          builder: (context, section, _) => LibraryScreen(
            library: _library,
            section: section,
            query: query,
            onSectionChanged: (value) {
              _libraryQuery.value = '';
              _librarySection.value = value;
            },
          ),
        ),
      ),
      ValueListenableBuilder<SettingsSection>(
        valueListenable: _settingsSection,
        builder: (context, section, _) => SettingsScreen(
          bridge: bridge,
          initialSection:
              MediaQuery.sizeOf(context).width >= NeuTokens.breakpointWide
                  ? section
                  : null,
          onSectionChanged: (value) => _settingsSection.value = value,
        ),
      ),
    ];
  }

  void _navigate(_ShellTab tab, int index) {
    if (tab == _ShellTab.devices) _deviceSection.value = index;
    if (tab == _ShellTab.backup) _backupSubTabNotifier.value = index;
    if (tab == _ShellTab.library) {
      _openLibrary(index);
      return;
    }
    if (tab == _ShellTab.settings) {
      _settingsSection.value = SettingsSection.values[index];
    }
    _selectTab(tab);
  }

  Future<void> _search() async {
    final result = await showNeuDialog<_SearchResult>(
      context: context,
      builder: (_) => _WorkspaceSearch(bridge: widget.bridge),
    );
    if (!mounted || result == null) return;
    switch (result) {
      case _SearchNavigateResult(:final destination):
        if (destination.tab == _ShellTab.library) {
          _openLibrary(destination.index, query: destination.query);
        } else {
          _navigate(destination.tab, destination.index);
        }
      case _SearchInspectPeerResult(:final peer):
        _inspectPeerById(peer.deviceId);
      case _SearchSendToPeerResult(:final peer):
        widget.bridge.selectPeer(peer.deviceId);
        _selectTab(_ShellTab.transfer);
    }
  }

  void _openSettings() {
    _selectTab(_ShellTab.settings);
  }

  void _selectTab(_ShellTab tab) {
    if (!_isSecondaryTab(_selectedTab)) {
      _lastPrimaryTab = _selectedTab;
    }
    if (_selectedTab == tab) return;
    setState(() => _selectedTab = tab);
    _composerVisibleNotifier.value = tab != _ShellTab.settings;
  }

  void _toggleMobileSecondary() {
    _selectTab(
      _isSecondaryTab(_selectedTab) ? _lastPrimaryTab : _ShellTab.settings,
    );
  }

  @override
  void initState() {
    super.initState();
    _library = Library(widget.bridge);
    unawaited(_library.init());
    _pages = _buildPages(widget.bridge);
    unawaited(_listenToSystemShares());
    widget.bridge.pendingPairRequestsNotifier
        .addListener(_onPendingPairRequests);
    unawaited(_hydratePersistedSettings());
  }

  @override
  void didUpdateWidget(covariant LanVaultShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bridge != widget.bridge) {
      _library.dispose();
      _library = Library(widget.bridge);
      unawaited(_library.init());
      oldWidget.bridge.pendingPairRequestsNotifier
          .removeListener(_onPendingPairRequests);
      widget.bridge.pendingPairRequestsNotifier
          .addListener(_onPendingPairRequests);
      _pages = _buildPages(widget.bridge);
    }
  }

  @override
  void dispose() {
    native.setMethodCallHandler(null);
    _library.dispose();
    widget.bridge.pendingPairRequestsNotifier
        .removeListener(_onPendingPairRequests);
    _deviceSection.dispose();
    _inspectPeerId.dispose();
    _inspectBackupRuleId.dispose();
    _settingsSection.dispose();
    _backupSubTabNotifier.dispose();
    _librarySection.dispose();
    _libraryQuery.dispose();
    _composerVisibleNotifier.dispose();
    _roleMode.dispose();
    super.dispose();
  }

  Future<void> _hydratePersistedSettings() async {
    try {
      final role = await widget.bridge.getRoleMode();
      _roleMode.value = role;
      await widget.bridge.getAutoReconnect();
      await widget.bridge.refreshPairedPeers();
      if (role.hasServer && !widget.bridge.serverRunningNotifier.value) {
        final autostart = await widget.bridge.getAutostartServer();
        if (autostart) {
          await widget.bridge.autostartLocalServer();
        }
      }
    } catch (_) {
      // 持久化读取失败时保留默认内存状态。
    }
  }

  void _onPendingPairRequests() {
    if (!mounted) return;
    if (_activePairDialogRequestId != null) return;
    final pending = widget.bridge.pendingPairRequestsNotifier.value;
    PendingPairRequestModel? nextRequest;
    for (final item in pending) {
      if (!_handledPairRequestIds.contains(item.requestId)) {
        nextRequest = item;
        break;
      }
    }
    if (nextRequest == null) return;

    final chosen = nextRequest;
    _activePairDialogRequestId = chosen.requestId;
    Future<void>.microtask(() {
      if (!mounted) return;
      unawaited(_showIncomingPairDialog(chosen));
    });
  }

  Future<void> _showIncomingPairDialog(PendingPairRequestModel request) async {
    // 区分正在提交的具体决策，确保加载指示器只出现在真正点击的按钮上；
    // 隐藏右上角关闭键，防止高风险来访配对请求被误点 X 静默丢弃并永久忽略。
    String? submittingAction;
    var resolved = false;
    var hasError = false;
    try {
      await showNeuDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) {
          return StatefulBuilder(
            builder: (context, setDialogState) {
              final busy = submittingAction != null;
              final neu = NeuTheme.of(context);
              return NeuDialog(
                title: '收到设备配对请求',
                subtitle: '请核对设备名称、来源 IP 与 32 位指纹；确认后对方将自动完成安全配对。',
                showCloseButton: false,
                actions: <Widget>[
                  if (hasError)
                    NeuButton(
                      label: '关闭',
                      tone: NeuButtonTone.neutral,
                      onPressed: busy
                          ? null
                          : () {
                              if (dialogContext.mounted) {
                                Navigator.of(dialogContext).pop();
                              }
                            },
                    ),
                  NeuButton(
                    label: '拒绝',
                    tone: NeuButtonTone.neutral,
                    loading: submittingAction == 'reject',
                    onPressed: busy
                        ? null
                        : () async {
                            setDialogState(() => submittingAction = 'reject');
                            try {
                              await widget.bridge.respondPairRequest(
                                requestId: request.requestId,
                                accept: false,
                              );
                              resolved = true;
                              _handledPairRequestIds.add(request.requestId);
                              if (dialogContext.mounted) {
                                Navigator.of(dialogContext).pop();
                              }
                              if (mounted) {
                                NeuToast.info(
                                  this.context,
                                  '已拒绝 ${request.deviceName} 的配对请求',
                                );
                              }
                            } catch (error) {
                              if (dialogContext.mounted) {
                                setDialogState(() {
                                  submittingAction = null;
                                  hasError = true;
                                });
                              }
                              if (mounted) {
                                NeuToast.error(
                                  this.context,
                                  LanVaultBridge.formatUserError(error),
                                );
                              }
                            }
                          },
                  ),
                  NeuButton(
                    label: '同意配对',
                    glyph: AppIconGlyph.shieldCheck,
                    tone: NeuButtonTone.primary,
                    loading: submittingAction == 'accept',
                    onPressed: busy
                        ? null
                        : () async {
                            setDialogState(() => submittingAction = 'accept');
                            try {
                              await widget.bridge.respondPairRequest(
                                requestId: request.requestId,
                                accept: true,
                              );
                              resolved = true;
                              _handledPairRequestIds.add(request.requestId);
                              if (dialogContext.mounted) {
                                Navigator.of(dialogContext).pop();
                              }
                              if (mounted) {
                                NeuToast.success(
                                  this.context,
                                  '已同意与 ${request.deviceName} 配对',
                                );
                              }
                            } catch (error) {
                              if (dialogContext.mounted) {
                                setDialogState(() {
                                  submittingAction = null;
                                  hasError = true;
                                });
                              }
                              if (mounted) {
                                NeuToast.error(
                                  this.context,
                                  LanVaultBridge.formatUserError(error),
                                );
                              }
                            }
                          },
                  ),
                ],
                child: NeuCard(
                  inset: true,
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          NeuIconBadge(
                            icon: request.osType
                                    .toLowerCase()
                                    .contains('android')
                                ? Icons.phone_android_rounded
                                : Icons.computer_rounded,
                            color: neu.accent,
                            backgroundColor: neu.accentSoft,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  request.deviceName,
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${request.osType} · ${request.remoteIp}',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (request.fingerprint.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 12),
                        Divider(height: 1, color: neu.dividerSubtle),
                        const SizedBox(height: 10),
                        Text(
                          '对方设备指纹（请与对端核对一致）',
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                        const SizedBox(height: 4),
                        SelectableText(
                          request.fingerprint,
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(
                                color: neu.textPrimary,
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.w500,
                              ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          );
        },
      );
    } finally {
      if (!resolved) {
        _handledPairRequestIds.add(request.requestId);
      }
      _activePairDialogRequestId = null;
      _onPendingPairRequests();
    }
  }

  String _titleForTab(_ShellTab tab) {
    return _desktopDestinations.firstWhere((item) => item.tab == tab).label;
  }

  Widget _buildAnimatedPageContent() {
    return SlideSwitchViewport(
      key: _pagesStackKey,
      index: _selectedTab.index,
      axis: MediaQuery.sizeOf(context).width >= NeuTokens.breakpointWide
          ? Axis.vertical
          : Axis.horizontal,
      children: _pages,
    );
  }

  Widget _buildPageStack() => _buildAnimatedPageContent();

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final isWide = MediaQuery.sizeOf(context).width >= NeuTokens.breakpointWide;
    final hasCustomChrome = WindowChrome.isSupported;

    final Widget content = isWide
        ? Row(
            children: <Widget>[
              _DesktopNavRail(
                bridge: widget.bridge,
                roleMode: _roleMode,
                device: _deviceSection,
                backup: _backupSubTabNotifier,
                settings: _settingsSection,
                library: _librarySection,
                onNavigate: _navigate,
                onBack: _toggleMobileSecondary,
                onSearch: _search,
                selectedTab: _selectedTab,
                showBrandHeader: !hasCustomChrome,
              ),
              Expanded(
                child: _buildPageStack(),
              ),
            ],
          )
        : Column(
            children: <Widget>[
              ValueListenableBuilder<int>(
                valueListenable: _librarySection,
                builder: (context, librarySection, _) => _MobileTopBar(
                  title: _selectedTab == _ShellTab.library
                      ? sections.keys.elementAt(
                          librarySection.clamp(0, sections.length - 1))
                      : _titleForTab(_selectedTab),
                  inSecondary: _isSecondaryTab(_selectedTab),
                  onSearch: _search,
                  onToggleSettings: _toggleMobileSecondary,
                ),
              ),
              Expanded(
                child: _buildPageStack(),
              ),
            ],
          );

    return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyK, control: true):
              _search,
        },
        child: Focus(
            autofocus: true,
            child: Scaffold(
              backgroundColor: neu.canvas,
              body: hasCustomChrome
                  ? Column(
                      children: <Widget>[
                        WindowsTitleBar(
                          centerWidget:
                              isWide ? _SearchButton(onTap: _search) : null,
                        ),
                        Expanded(
                          child: SafeArea(top: false, child: content),
                        ),
                      ],
                    )
                  : SafeArea(child: content),
              bottomNavigationBar: isWide
                  ? null
                  : _MobileNavBar(
                      destinations: _mobileDestinations,
                      selectedTab: _selectedTab,
                      onSelected: _selectTab,
                    ),
            )));
  }
}

// 移动端与窄窗顶部标题栏：左置品牌标与当前页标题，右置搜索、日夜切换与设置入口（均为 48px 触达区）。
class _MobileTopBar extends StatelessWidget {
  const _MobileTopBar({
    required this.title,
    required this.inSecondary,
    required this.onSearch,
    required this.onToggleSettings,
  });

  final String title;
  final bool inSecondary;
  final VoidCallback onSearch;
  final VoidCallback onToggleSettings;

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final compact = MediaQuery.sizeOf(context).width < 390;
    return Container(
      padding: EdgeInsets.fromLTRB(
        compact ? 14 : 20,
        compact ? 8 : 10,
        compact ? 10 : 16,
        compact ? 6 : 8,
      ),
      decoration: BoxDecoration(
        color: neu.canvas,
        border: Border(
          bottom: BorderSide(
            color: neu.dividerSubtle.withValues(alpha: 0.65),
          ),
        ),
      ),
      child: Row(
        children: <Widget>[
          if (!WindowChrome.isSupported) ...[
            BrandLanding.mark(context, const BrandLogoMark(size: 24)),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: BrandLanding.label(
              context,
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontSize: compact ? 20 : 22,
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
          ),
          SizedBox(width: compact ? 6 : 8),
          Semantics(
            button: true,
            label: '搜索功能或设备',
            child: Tooltip(
              message: '搜索功能或设备',
              child: InkWell(
                onTap: onSearch,
                borderRadius:
                    const BorderRadius.all(Radius.circular(NeuRadius.pill)),
                child: Container(
                  width: NeuTokens.minMobileTouchTarget,
                  height: NeuTokens.minMobileTouchTarget,
                  decoration: BoxDecoration(
                    color: neu.surface,
                    shape: BoxShape.circle,
                    border: Border.all(color: neu.hairlineBorder),
                    boxShadow: neu.controlShadows,
                  ),
                  child: Center(
                    child: AppSvgIcon(
                      AppIconGlyph.search,
                      size: 18,
                      color: neu.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (!WindowChrome.isSupported) ...<Widget>[
            SizedBox(width: compact ? 6 : 8),
            Builder(
              builder: (toggleContext) => Semantics(
                button: true,
                label: neu.isDark ? '切换日间模式' : '切换夜间模式',
                child: Tooltip(
                  message: neu.isDark ? '切换日间模式' : '切换夜间模式',
                  child: InkWell(
                    onTap: () => ThemeRevealHost.of(toggleContext).reveal(
                      toggleContext,
                      () => AppearanceScope.of(toggleContext).toggleLightDark(),
                    ),
                    borderRadius:
                        const BorderRadius.all(Radius.circular(NeuRadius.pill)),
                    child: Container(
                      width: NeuTokens.minMobileTouchTarget,
                      height: NeuTokens.minMobileTouchTarget,
                      decoration: BoxDecoration(
                        color: neu.surface,
                        shape: BoxShape.circle,
                        border: Border.all(color: neu.hairlineBorder),
                        boxShadow: neu.controlShadows,
                      ),
                      child: Icon(
                        neu.isDark
                            ? Icons.light_mode_outlined
                            : Icons.dark_mode_outlined,
                        size: 20,
                        color: neu.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
          SizedBox(width: compact ? 6 : 8),
          Semantics(
            button: true,
            label: inSecondary ? '返回' : '打开设置',
            child: Tooltip(
              message: inSecondary ? '返回工作台' : '打开设置',
              child: InkWell(
                onTap: onToggleSettings,
                borderRadius:
                    const BorderRadius.all(Radius.circular(NeuRadius.pill)),
                child: Container(
                  width: NeuTokens.minMobileTouchTarget,
                  height: NeuTokens.minMobileTouchTarget,
                  decoration: BoxDecoration(
                    color: inSecondary ? neu.accentSoft : neu.surface,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: inSecondary
                          ? neu.accent.withValues(alpha: 0.35)
                          : neu.hairlineBorder,
                    ),
                    boxShadow: neu.controlShadows,
                  ),
                  child: Center(
                    child: AppSvgIcon(
                      inSecondary ? AppIconGlyph.back : AppIconGlyph.settings,
                      size: 19,
                      color: inSecondary ? neu.accent : neu.textPrimary,
                      active: inSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// 移动端底部导航栏：保留用户确认的 5 项入口（总览/设备/备份/存储/传输），
// 使用与桌面侧栏一致的成套线性 SVG 搭配中文标签，强化位置识别并保持单手 48px 触控命中。
class _MobileNavBar extends StatelessWidget {
  const _MobileNavBar({
    required this.destinations,
    required this.selectedTab,
    required this.onSelected,
  });

  final List<_NavItem> destinations;
  final _ShellTab selectedTab;
  final ValueChanged<_ShellTab> onSelected;

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          decoration: BoxDecoration(
            color: neu.surface.withValues(alpha: neu.isDark ? 0.88 : 0.92),
            border: Border(
              top: BorderSide(color: neu.hairlineBorder, width: 1),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Row(
                children: <Widget>[
                  for (final item in destinations)
                    Expanded(
                      child: _MobileNavTab(
                        item: item,
                        selected: item.tab == selectedTab,
                        onTap: () => onSelected(item.tab),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileNavTab extends StatefulWidget {
  const _MobileNavTab({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final _NavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_MobileNavTab> createState() => _MobileNavTabState();
}

class _MobileNavTabState extends State<_MobileNavTab> {
  bool _focused = false;

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter ||
        event.logicalKey == LogicalKeyboardKey.space) {
      widget.onTap();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    return RepaintBoundary(
      child: Semantics(
        button: true,
        selected: widget.selected,
        label: widget.item.label,
        child: Focus(
          onKeyEvent: _handleKey,
          onFocusChange: (focused) => setState(() => _focused = focused),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 50),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: const BorderRadius.all(Radius.circular(12)),
                    border: Border.all(
                      color: _focused ? neu.accent : Colors.transparent,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      AnimatedContainer(
                        duration: NeuMotion.resolveState(context),
                        padding: const EdgeInsets.symmetric(
                          vertical: 5,
                          horizontal: 14,
                        ),
                        decoration: BoxDecoration(
                          color: widget.selected
                              ? neu.accent
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: AppSvgIcon(
                          widget.item.glyph,
                          size: 18,
                          active: widget.selected,
                          color: widget.selected
                              ? neu.onAccent
                              : neu.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        widget.item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 15 / 11.5,
                          // 选中与未选中保持同字重（w500），避免切换底部导航时文字宽度微抖。
                          fontWeight: FontWeight.w500,
                          color: widget.selected
                              ? neu.textPrimary
                              : neu.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
