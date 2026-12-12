import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../bridge/lanvault_bridge.dart';
import '../../bridge/system_env_helper.dart';
import '../../theme/motion_slide.dart';
import '../../theme/nav_icons.dart';
import '../../theme/neu_theme.dart';
import '../../theme/neu_toast.dart';
import '../../widgets/workspace_controls.dart';
import '../desktop/desktop_viewer.dart';
import '../library/library_screen.dart' show sections;

// 总览页（我的空间）。
// 主任务：让用户打开应用 3 秒内确认本机服务与空间是否正常、设备是否在线、最近是否完成备份，
// 并能一键跳到指定设备详情、指定备份规则、存储池或完整性校验。
// 工作分区：宽屏（>= 956）维持 68:32 双栏，左列承接主焦点（配额/告警/活跃同步/引导）、备份任务与最近活动，
// 右列承接我的设备、存储池与数据健康；窄窗与手机纵向折叠，保持同一阅读顺序且不依赖悬停。
// 交互边界：只读指标、可进入对象行、集合跳转入口和命令动作使用不同控件样式区分，避免平铺同色灰字。
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.bridge,
    this.onOpenSnapshots,
    this.onOpenLibrary,
    this.onOpenVault,
    this.onOpenPairing,
    this.onInspectPeer,
    this.onAddDevice,
    this.onOpenSettings,
    this.onOpenServiceSettings,
    this.onOpenBackup,
    this.onInspectBackupRule,
    this.onOpenIntegrityCheck,
    this.onOpenTransfer,
    this.onOpenTransferTo,
  });

  final LanVaultBridge bridge;
  final VoidCallback? onOpenSnapshots;
  final ValueChanged<int>? onOpenLibrary;
  final VoidCallback? onOpenVault;
  final VoidCallback? onOpenPairing;
  final ValueChanged<PairedPeerModel>? onInspectPeer;
  final VoidCallback? onAddDevice;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onOpenServiceSettings;
  final VoidCallback? onOpenBackup;
  final ValueChanged<String>? onInspectBackupRule;
  final VoidCallback? onOpenIntegrityCheck;
  final VoidCallback? onOpenTransfer;
  final ValueChanged<PairedPeerModel>? onOpenTransferTo;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with WidgetsBindingObserver {
  SystemOverviewModel? _overview;
  List<VaultSummaryModel> _vaults = const <VaultSummaryModel>[];
  SyncProgressEvent? _lastSync;
  StreamSubscription<SyncProgressEvent>? _syncSub;
  Timer? _pollTimer;
  bool _loading = true;
  bool _loadFailed = false;
  bool _refreshing = false;
  bool _batteryBannerDismissed = false;
  RoleMode? _role;
  List<SyncRuleModel> _rules = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncSub = widget.bridge.subscribeSyncProgress().listen((event) {
      if (!mounted) return;
      setState(() => _lastSync = event);
    });
    widget.bridge.serverStateVersion.addListener(_onExternalStateChange);
    unawaited(_refreshAll(silent: false));
    _pollTimer = Timer.periodic(
      const Duration(seconds: 6),
      (_) => unawaited(_refreshAll(silent: true)),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 退到后台暂停轮询，避免无界面时按 6s 间隔持续调用 FFI。
    if (state == AppLifecycleState.resumed) {
      _pollTimer ??= Timer.periodic(
        const Duration(seconds: 6),
        (_) => unawaited(_refreshAll(silent: true)),
      );
      unawaited(_refreshAll(silent: true));
    } else {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _syncSub?.cancel();
    widget.bridge.serverStateVersion.removeListener(_onExternalStateChange);
    super.dispose();
  }

  void _onExternalStateChange() {
    if (!mounted) return;
    unawaited(_refreshAll(silent: true));
  }

  Future<void> _refreshAll({required bool silent}) async {
    if (_refreshing) return;
    _refreshing = true;
    if (!silent && mounted) setState(() => _loading = true);
    try {
      final results = await Future.wait<Object>(<Future<Object>>[
        widget.bridge.getSystemOverview(),
        widget.bridge.listVaults(),
        widget.bridge.getRoleMode(),
        widget.bridge.listSyncRules(),
      ]);
      if (!mounted) return;
      setState(() {
        _role = results[2] as RoleMode;
        _rules = results[3] as List<SyncRuleModel>;
        _overview = results[0] as SystemOverviewModel;
        _vaults = results[1] as List<VaultSummaryModel>;
        _loading = false;
        _loadFailed = false;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
      if (!silent) {
        NeuToast.error(context, LanVaultBridge.formatUserError(err));
      }
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _requestBatteryWhitelist() async {
    try {
      final granted = await widget.bridge.requestBatteryExemption();
      if (!mounted) return;
      if (granted) {
        setState(() => _batteryBannerDismissed = true);
        NeuToast.success(context, '已开启后台电池白名单');
      } else {
        NeuToast.info(context, '请在系统设置中允许 EveryoneNAS 后台无限制运行');
      }
    } catch (err) {
      if (!mounted) return;
      NeuToast.error(context, LanVaultBridge.formatUserError(err));
    }
  }

  bool _isSyncActive(SyncProgressEvent? sync) {
    if (sync == null) return false;
    final st = sync.status.toLowerCase();
    return st.contains('running') ||
        st.contains('uploading') ||
        st.contains('syncing') ||
        st.contains('scanning');
  }

  Future<void> _openLibraryDirectoryDialog() async {
    if (widget.onOpenLibrary == null) return;
    final entries = sections.entries.toList(growable: false);
    final picked = await showNeuDialog<int>(
      context: context,
      builder: (ctx) => NeuDialog(
        title: '文件与应用中心',
        subtitle: '选择一个本地存储、媒体、协作或运维模块打开。',
        maxWidth: 460,
        actions: <Widget>[
          NeuButton(
            label: '取消',
            onPressed: () => Navigator.of(ctx).pop(),
          ),
        ],
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 380),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (var i = 0; i < entries.length; i++)
                  WorkspaceObjectRow(
                    title: entries[i].key,
                    leading: Icon(
                      entries[i].value,
                      size: 18,
                      color: NeuTheme.of(ctx).textSecondary,
                    ),
                    showChevron: true,
                    showDivider: i < entries.length - 1,
                    minHeight: 48,
                    onTap: () => Navigator.of(ctx).pop(i),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (picked != null && mounted) {
      widget.onOpenLibrary!(picked);
    }
  }

  // Android 后台保活引导横幅：仅在 Android 服务端运行且用户未关闭时出现，
  // 统一使用 WorkspaceStatusBanner 区分可恢复系统引导与业务数据。
  Widget _buildAndroidKeepAliveTip(BuildContext context) {
    return WorkspaceStatusBanner(
      tone: NeuStatusTone.accent,
      message: '开启电池白名单可防止锁屏后后台服务休眠。',
      dismissible: true,
      onDismiss: () => setState(() => _batteryBannerDismissed = true),
      action: NeuButton(
        size: ControlSize.small,
        label: '去开启',
        onPressed: _requestBatteryWhitelist,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = _overview;
    if (data == null) {
      return Center(
        child: _loadFailed
            ? NeuEmptyState(
                icon: Icons.cloud_off_outlined,
                title: '无法读取总览',
                subtitle: '请检查本机服务和存储池状态。',
                action: Wrap(spacing: 8, children: [
                  if (widget.onOpenLibrary != null)
                    NeuButton(
                        label: '文件中心',
                        onPressed: () => widget.onOpenLibrary!(0)),
                  NeuButton(
                    label: '重新加载',
                    tone: NeuButtonTone.primary,
                    onPressed: () => _refreshAll(silent: false),
                  )
                ]),
              )
            : const Padding(
                padding: EdgeInsets.all(24),
                child: NeuPageContainer(
                  child: NeuSkeletonCard(rows: 4),
                ),
              ),
      );
    }

    return ValueListenableBuilder<List<PairedPeerModel>>(
      valueListenable: widget.bridge.pairedPeersNotifier,
      builder: (context, peers, _) => LayoutBuilder(
        builder: (context, bounds) {
          final n = NeuTheme.of(context);
          final text = Theme.of(context).textTheme;
          final desktop =
              MediaQuery.sizeOf(context).width >= NeuTokens.breakpointWide;
          final split = bounds.maxWidth >= 956;
          // 直接以实时 pairedPeersNotifier 为准，避免已离线设备继续计入旧概览快照。
          final online = peers.isNotEmpty
              ? peers.where((p) => p.online).length
              : data.onlinePeerCount;
          final summaryParts = <String>[
            if (_role == RoleMode.clientOnly)
              '仅客户端'
            else if (data.serverRunning)
              '本机服务运行中'
            else
              '本机服务未启动',
            if (data.serverRunning && data.lanIp.isNotEmpty && desktop)
              data.lanIp,
            '$online 台设备在线',
          ];

          // 总览 / 我的设备区。显示完整集合计数，超过 3 台时显式标明「显示前 3 项」；
          // 点设备名直达该设备详情（按 deviceId 透传），且在线/离线状态常驻不消失。
          final devices = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // 对齐例外（四段式）：
              // 默认规则：双栏顶部内容均从 y=0 起排；
              // 这里为何偏离：左列主摘要卡带 16px 顶内距，右列无卡片外框，补 16px topInset 使「剩余配额」与「我的设备」共水平中轴；
              // 只在什么条件生效：仅宽屏双栏（split == true, width >= 956）生效；
              // 怎样确认没有误伤：workbench_layout_test.dart 在 1180/1360/1600 宽度校验两标题 center.dy 误差 ≤0.5px。
              if (split) const SizedBox(height: WorkspaceGrid.topInset),
              WorkspaceSectionHeader(
                title: '我的设备',
                count: peers.length,
                truncationHint: peers.length > 3 ? '显示前 3 项' : null,
                actionLabel: '全部',
                onAction: widget.onOpenPairing,
              ),
              const SizedBox(height: 4),
              if (peers.isEmpty) _note(context, '配对后可在这里查看设备状态、发送文件或申请远程桌面。'),
              for (final peer in peers.take(3))
                _PeerRow(
                  bridge: widget.bridge,
                  peer: peer,
                  onInspect: () {
                    if (widget.onInspectPeer != null) {
                      widget.onInspectPeer!(peer);
                    } else {
                      widget.onOpenPairing?.call();
                    }
                  },
                  onSend: () => widget.onOpenTransferTo?.call(peer),
                ),
            ],
          );

          final hasPools = _role!.hasServer && _vaults.isNotEmpty;
          // 客户端角色下始终展示备份任务或「配置备份」新手引导，不因产生设备连接活动而提前消失。
          final showTasks = _role!.hasClient;

          // 总览 / 存储池区。按配额显示各池用量条与离线卷告警，点击弹出池明细。
          final pools = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (_role?.hasServer == true && _vaults.isNotEmpty) ...<Widget>[
                WorkspaceSectionHeader(
                  title: '存储池',
                  count: _vaults.length,
                  truncationHint: _vaults.length > 4 ? '显示前 4 项' : null,
                  actionLabel: '管理',
                  onAction: widget.onOpenVault,
                ),
                const SizedBox(height: 4),
                for (final vault in _vaults.take(4)) _pool(context, vault),
              ],
            ],
          );

          // 总览 / 数据健康区。修正旧版行尾写“检查”却只跳存储页的误导：
          // 明确写清巡检范围（本机全部存储池）并用小型描边按钮指向完整性校验页。
          final healthDamaged = data.corruptedChunks > 0 ||
              data.bitRotHealth == BitRotHealth.corrupted;
          final health = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (hasPools) ...<Widget>[
                const WorkspaceSectionHeader(title: '数据健康'),
                const SizedBox(height: 4),
                WorkspaceObjectRow(
                  title: data.bitRotHealth.displayLabel,
                  subtitle: data.corruptedChunks > 0
                      ? '发现 ${data.corruptedChunks} 个损坏块，请及时校验修复'
                      : '全部存储池块状态正常',
                  leading: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: healthDamaged ? n.dangerSoft : n.healthySoft,
                      borderRadius: const BorderRadius.all(Radius.circular(8)),
                    ),
                    child: Center(
                      child: AppSvgIcon(
                        AppIconGlyph.shieldCheck,
                        size: 16,
                        color: healthDamaged ? n.danger : n.healthy,
                      ),
                    ),
                  ),
                  trailingActions: <Widget>[
                    NeuButton(
                      size: ControlSize.small,
                      label: healthDamaged ? '立即巡检' : '查看校验',
                      tone: healthDamaged
                          ? NeuButtonTone.danger
                          : NeuButtonTone.neutral,
                      onPressed:
                          widget.onOpenIntegrityCheck ?? widget.onOpenVault,
                    ),
                  ],
                  onTap: widget.onOpenIntegrityCheck ?? widget.onOpenVault,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                ),
              ],
            ],
          );

          // 总览 / 备份任务区。点具体规则直达备份页并展开该规则详情；
          // 明确区分单条规则“未启用”、全局“自动备份已暂停”与调度计划，避免混用文案。
          final tasks = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (_role?.hasClient == true &&
                  data.syncRuleCount > 0) ...<Widget>[
                WorkspaceSectionHeader(
                  title: '备份任务',
                  count: _rules.length,
                  truncationHint: _rules.length > 3 ? '显示前 3 项' : null,
                  actionLabel: '管理',
                  onAction: widget.onOpenBackup,
                ),
                const SizedBox(height: 4),
                for (final rule in _rules.take(3))
                  _backupRuleRow(context, rule, syncPaused: data.syncPaused),
              ],
              if (data.syncRuleCount == 0 && _role!.hasClient) ...<Widget>[
                const WorkspaceSectionHeader(title: '配置备份'),
                const SizedBox(height: 4),
                if (peers.isEmpty)
                  WorkspaceObjectRow(
                    title: '连接一台主机',
                    subtitle: '核对 32 位设备指纹确认身份，再选择备份目标。',
                    leading: _rowIcon(n, AppIconGlyph.devices),
                    trailingActions: <Widget>[
                      NeuButton(
                        size: ControlSize.small,
                        label: '添加设备',
                        onPressed: widget.onAddDevice ?? widget.onOpenPairing,
                      ),
                    ],
                    onTap: widget.onAddDevice ?? widget.onOpenPairing,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                  ),
                WorkspaceObjectRow(
                  title: '选择自动备份的文件夹',
                  subtitle: '从照片或工作文档开始，按需选择实时、每日或手动计划。',
                  leading: _rowIcon(n, AppIconGlyph.folder),
                  trailingActions: <Widget>[
                    NeuButton(
                      size: ControlSize.small,
                      label: '配置任务',
                      onPressed: widget.onOpenBackup,
                    ),
                  ],
                  onTap: widget.onOpenBackup,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                ),
              ],
            ],
          );

          // 总览 / 最近活动区。时间戳保持等宽数字与弱对比，右置轻量箭头提示点击可跳转溯源。
          final activity = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (data.recentActivities.isNotEmpty) ...<Widget>[
                WorkspaceSectionHeader(
                  title: '最近活动',
                  count: data.recentActivities.length,
                  truncationHint:
                      data.recentActivities.length > 5 ? '显示前 5 项' : null,
                ),
                const SizedBox(height: 4),
                for (final a in data.recentActivities.take(5))
                  WorkspaceObjectRow(
                    title: a.title,
                    subtitle: a.detail,
                    subtitleTooltip: a.detail,
                    leading: _rowIcon(
                      n,
                      switch (a.kind) {
                        'transfer' => AppIconGlyph.transfer,
                        'device' => AppIconGlyph.devices,
                        'backup' => AppIconGlyph.backup,
                        _ => AppIconGlyph.storage,
                      },
                    ),
                    status: Text(
                      LanVaultBridge.formatRelativeTime(a.timestamp),
                      style: text.labelMedium?.copyWith(
                        color: n.textSecondary,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                    showChevron: true,
                    onTap: switch (a.kind) {
                      'transfer' => widget.onOpenTransfer,
                      'device' => widget.onOpenPairing,
                      'backup' => widget.onOpenSnapshots,
                      _ => widget.onOpenVault,
                    },
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                  ),
              ],
            ],
          );

          return RefreshIndicator(
            onRefresh: () => _refreshAll(silent: false),
            child: SingleChildScrollView(
              primary: false,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                WorkspaceSpacing.page(context),
                desktop ? 24 : 12,
                WorkspaceSpacing.page(context),
                36,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1360),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      // 总览页头：主标题 + 实时服务状态点摘要 + 刷新按钮 + 唯一主动作「添加设备」。
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: <Widget>[
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                if (desktop)
                                  Text('我的空间', style: text.headlineSmall),
                                if (desktop) const SizedBox(height: 5),
                                Row(
                                  children: <Widget>[
                                    Container(
                                      width: 7,
                                      height: 7,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: _role == RoleMode.clientOnly
                                            ? n.accent
                                            : (data.serverRunning
                                                ? n.healthy
                                                : n.warning),
                                      ),
                                    ),
                                    const SizedBox(width: 7),
                                    Expanded(
                                      child: Text(
                                        summaryParts.join('  ·  '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: text.bodySmall,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          NeuButton(
                            size: ControlSize.small,
                            label: desktop ? '刷新' : '',
                            glyph: AppIconGlyph.refresh,
                            semanticLabel: '刷新总览',
                            loading: _loading,
                            onPressed: _loading
                                ? null
                                : () => _refreshAll(silent: false),
                          ),
                          const SizedBox(width: 8),
                          NeuButton(
                            label: '添加设备',
                            glyph: AppIconGlyph.plus,
                            tone: NeuButtonTone.primary,
                            onPressed:
                                widget.onAddDevice ?? widget.onOpenPairing,
                          ),
                        ],
                      ),
                      if (widget.onOpenLibrary != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: <Widget>[
                              for (final (i, item) in const <(String, int, AppIconGlyph)>[
                                ('文件中心', 0, AppIconGlyph.folder),
                                ('电视与投屏', 1, AppIconGlyph.remoteDesktop),
                                ('影音阅读', 2, AppIconGlyph.overview),
                                ('AI 检索 · 延期', 3, AppIconGlyph.search),
                                ('家庭分享', 4, AppIconGlyph.transfer),
                                ('同步与下载', 5, AppIconGlyph.backup),
                                ('云盘', 10, AppIconGlyph.storage),
                              ].indexed)
                                if (desktop || i < 3)
                                  NeuButton(
                                    size: ControlSize.small,
                                    tone: NeuButtonTone.neutral,
                                    glyph: item.$3,
                                    label: item.$1,
                                    onPressed: () =>
                                        widget.onOpenLibrary!(item.$2),
                                  ),
                              if (!desktop)
                                NeuButton(
                                  size: ControlSize.small,
                                  tone: NeuButtonTone.neutral,
                                  glyph: AppIconGlyph.more,
                                  label: '更多应用',
                                  onPressed: _openLibraryDirectoryDialog,
                                ),
                            ],
                          ),
                        ),
                      if (_loadFailed) ...<Widget>[
                        const SizedBox(height: 14),
                        WorkspaceStatusBanner(
                          tone: NeuStatusTone.warning,
                          message: '最近一次刷新失败，当前显示的是上次读取的数据。',
                          action: NeuButton(
                            size: ControlSize.small,
                            label: '重试',
                            onPressed: () => _refreshAll(silent: false),
                          ),
                        ),
                      ],
                      const SizedBox(height: 22),
                      if (Platform.isAndroid &&
                          !_batteryBannerDismissed &&
                          data.serverRunning) ...<Widget>[
                        _buildAndroidKeepAliveTip(context),
                        const SizedBox(height: 14),
                      ],
                      if (split) ...<Widget>[
                        _columns(_focus(context, data, peers), devices),
                        const SizedBox(height: WorkspaceSpacing.sectionGap),
                        if (showTasks) ...<Widget>[
                          _columns(tasks, pools),
                          if (data.recentActivities.isNotEmpty || hasPools)
                            const SizedBox(height: WorkspaceGrid.gap),
                          _columns(activity, health),
                        ] else
                          _columns(
                            activity,
                            Column(
                              children: <Widget>[
                                pools,
                                if (hasPools)
                                  const SizedBox(height: WorkspaceGrid.gap),
                                health,
                              ],
                            ),
                          ),
                      ] else ...<Widget>[
                        _focus(context, data, peers),
                        const SizedBox(height: WorkspaceSpacing.sectionGap),
                        devices,
                        if (showTasks) ...<Widget>[
                          const SizedBox(height: WorkspaceGrid.gap),
                          tasks,
                        ],
                        if (_role!.hasServer && _vaults.isNotEmpty) ...<Widget>[
                          const SizedBox(height: WorkspaceSpacing.sectionGap),
                          pools,
                          const SizedBox(height: WorkspaceGrid.gap),
                          health,
                        ],
                        const SizedBox(height: WorkspaceSpacing.sectionGap),
                        activity,
                      ],
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _rowIcon(NeuTheme n, AppIconGlyph glyph) {
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: n.insetSurface,
        borderRadius: const BorderRadius.all(Radius.circular(8)),
      ),
      child: Center(
        child: AppSvgIcon(glyph, size: 16, color: n.textSecondary),
      ),
    );
  }

  // 双栏比例 68:32，左右分区共用行容器以防一侧记录条数变化挤压下一组分区起点。
  Widget _columns(Widget main, Widget aside) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(flex: 68, child: main),
          const SizedBox(width: WorkspaceSpacing.gutter),
          Expanded(flex: 32, child: aside),
        ],
      );

  Widget _note(BuildContext context, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
        child: Text(value, style: Theme.of(context).textTheme.bodySmall),
      );

  Widget _backupRuleRow(
    BuildContext context,
    SyncRuleModel rule, {
    required bool syncPaused,
  }) {
    final n = NeuTheme.of(context);
    final displayName = SystemEnvHelper.folderDisplayName(rule.localDir);
    final (String statusLabel, NeuStatusTone statusTone) = !rule.enabled
        ? ('未启用', NeuStatusTone.neutral)
        : syncPaused
            ? ('全局已暂停', NeuStatusTone.warning)
            : (rule.scheduleLabel, NeuStatusTone.neutral);

    return WorkspaceObjectRow(
      title: displayName,
      subtitle: rule.localDir,
      subtitleTooltip: rule.localDir,
      leading: _rowIcon(n, AppIconGlyph.folder),
      status: NeuStatusBadge(
        label: statusLabel,
        tone: statusTone,
        showDot: !rule.enabled || syncPaused,
      ),
      showChevron: true,
      onTap: () {
        if (widget.onInspectBackupRule != null) {
          widget.onInspectBackupRule!(rule.ruleId);
        } else {
          widget.onOpenBackup?.call();
        }
      },
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
    );
  }

  Widget _pool(BuildContext context, VaultSummaryModel v) {
    final n = NeuTheme.of(context);
    final text = Theme.of(context).textTheme;
    final ratio =
        v.quotaBytes == 0 ? 0.0 : (v.usedBytes / v.quotaBytes).clamp(0.0, 1.0);
    final offlineVolumes = v.volumes.where((vol) => !vol.isOnline).length;
    return LightSurface(
      radius: 8,
      child: InkWell(
        borderRadius: const BorderRadius.all(Radius.circular(8)),
        onTap: () => showNeuDialog<void>(
          context: context,
          builder: (ctx) => NeuDialog(
            title: v.name,
            subtitle: '配额为本机为此存储池设定的容量上限，不等同于磁盘全部物理剩余空间。',
            actions: <Widget>[
              NeuButton(
                label: '关闭',
                onPressed: () => Navigator.pop(ctx),
              ),
              NeuButton(
                label: '管理存储',
                tone: NeuButtonTone.primary,
                onPressed: () {
                  Navigator.pop(ctx);
                  widget.onOpenVault?.call();
                },
              ),
            ],
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                NeuKeyValueRow(
                  label: '已用容量',
                  value: SystemEnvHelper.formatBytes(v.usedBytes),
                ),
                NeuKeyValueRow(
                  label: '设定配额',
                  value: SystemEnvHelper.formatBytes(v.quotaBytes),
                ),
                NeuKeyValueRow(
                  label: '端到端加密',
                  value: v.e2eeEnabled ? '已开启' : '已关闭',
                ),
                for (final vol in v.volumes)
                  NeuKeyValueRow(
                    label: vol.isOnline ? '挂载卷 · 在线' : '挂载卷 · 离线',
                    value: vol.mountPath,
                    valueColor: vol.isOnline ? null : n.warning,
                  ),
              ],
            ),
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: n.dividerSubtle)),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: WorkspaceGrid.row),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 11),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          v.name,
                          style: text.titleSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (offlineVolumes > 0) ...<Widget>[
                        const SizedBox(width: 6),
                        NeuStatusBadge(
                          label: '$offlineVolumes 卷离线',
                          tone: NeuStatusTone.warning,
                        ),
                      ],
                      const SizedBox(width: 8),
                      Text(
                        v.quotaBytes > 0 ? '${(ratio * 100).round()}%' : '未设配额',
                        style: text.labelMedium?.copyWith(
                          color: n.textPrimary,
                          fontWeight: FontWeight.w500,
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                      const SizedBox(width: 4),
                      AppSvgIcon(
                        AppIconGlyph.chevronRight,
                        size: 13,
                        color: n.slateMuted,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  NeuProgressBar(
                    value: ratio,
                    height: 4,
                    showPercentage: false,
                    fillColor: ratio >= 0.9
                        ? n.danger
                        : (offlineVolumes > 0 ? n.warning : n.textPrimary),
                    trackColor: n.textPrimary.withValues(alpha: .12),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _focus(
    BuildContext context,
    SystemOverviewModel data,
    List<PairedPeerModel> peers,
  ) {
    final server = _role!.hasServer;
    final sync = _lastSync;
    final offline =
        server && _vaults.any((v) => v.volumes.any((vol) => !vol.isOnline));
    final damaged = server &&
        (data.corruptedChunks > 0 ||
            data.bitRotHealth == BitRotHealth.corrupted);
    final fresh = data.vaultCount == 0 &&
        data.pairedPeerCount == 0 &&
        peers.isEmpty &&
        data.syncRuleCount == 0;
    final stopped = server && !data.serverRunning && data.vaultCount > 0;
    final active = _role!.hasClient && _isSyncActive(sync);
    final capacity = server && data.vaultQuotaBytes > 0;
    final bytes = SystemEnvHelper.formatBytes(
      math.max(0, data.vaultQuotaBytes - data.vaultUsedBytes),
    );
    final quota = SystemEnvHelper.formatBytes(data.vaultQuotaBytes);
    final used = SystemEnvHelper.formatBytes(data.vaultUsedBytes);

    if (damaged) {
      return _Summary(
        label: '需要关注',
        value: '发现 ${data.corruptedChunks} 个损坏块',
        detail: '请立即运行全库完整性校验并排查对应挂载卷。',
        action: '立即校验',
        open: widget.onOpenIntegrityCheck ?? widget.onOpenVault,
        warning: true,
      );
    }
    if (offline) {
      return _Summary(
        label: '需要关注',
        value: '存储卷离线',
        detail: '请检查存储池与挂载卷连接状态。',
        action: '查看存储',
        open: widget.onOpenVault,
        warning: true,
      );
    }
    if (stopped) {
      return _Summary(
        label: '需要关注',
        value: '本机服务已停止',
        detail: '本机存储服务未在运行，其他设备暂时无法连接。',
        action: '服务设置',
        open: widget.onOpenServiceSettings ?? widget.onOpenSettings,
        warning: true,
      );
    }
    if (active && sync != null) {
      return _Summary(
        label: '正在备份（聚合进度）',
        value: sync.totalBytes == 0
            ? '正在扫描'
            : '${(100 * sync.progressRatio).round()}%',
        detail: '${SystemEnvHelper.formatBytes(sync.bytesProcessed)} 已处理',
        extra: sync.throughputBps > 0
            ? '${SystemEnvHelper.formatBytes(sync.throughputBps)}/s'
            : '',
        progress: sync.totalBytes > 0 ? sync.progressRatio : null,
        active: true,
        action: '查看备份',
        open: widget.onOpenBackup,
      );
    }
    if (fresh) {
      return _Summary(
        label: '开始使用',
        value: server ? '建立你的存储空间' : '连接存储设备',
        detail: server ? '选择一个文件夹，用来保存设备上的备份。' : '配对一台主机，再选择需要备份的文件夹。',
        action: server ? '管理存储' : '添加设备',
        open: server
            ? widget.onOpenVault
            : widget.onAddDevice ?? widget.onOpenPairing,
      );
    }
    if (!capacity) {
      return _Summary(
        label: '备份规则',
        value: '${data.syncRuleCount} 条',
        detail: data.syncPaused ? '全局自动备份已暂停' : '查看来源文件夹与备份计划。',
        action: _role!.hasClient ? '管理备份' : '查看存储',
        open: _role!.hasClient ? widget.onOpenBackup : widget.onOpenVault,
      );
    }
    return _Summary(
      label: '剩余配额',
      value: bytes,
      detail: '已用 $used  /  总配额 $quota',
      extra: '已用 ${(data.storageRatio * 100).toStringAsFixed(1)}%',
      progress: data.storageRatio,
      action: '查看存储',
      open: widget.onOpenVault,
      quotaHint: '剩余配额按已设总配额减去已用空间计算，不等同于磁盘物理剩余空间。',
    );
  }
}

// 总览 / 主焦点摘要卡（配额 / 实时同步 / 首次引导 / 异常提醒）。
// 排版与视觉层级：
// - 顶部标签“剩余配额”为说明性上下文（13.5/20 Medium 次级色），不与下方 16px Bold 分区标题同权；
// - 主数字采用 48px（窄屏 42px）真实 Bold 700 + 21px Medium 单位共基线；
// - 对齐例外（四段式）：
//   默认规则：卡内所有元素沿左侧容器内缘 x=0 机械排齐；
//   这里为何偏离：思源黑体数字“1”左侧字面留白显著宽于“4”，大号数字按千分 em bearing 表施加负偏移补偿墨迹；
//   只在什么条件生效：仅作用于 42–48px 大号主指标数字的视觉绘制，不移动点击热区；
//   怎样确认没有误伤：浅/深色与 1.25x 截图目视复核 1/4/8 与下方进度条左缘齐平，换字族或字号时须复测。
class _Summary extends StatelessWidget {
  const _Summary({
    required this.label,
    required this.value,
    required this.detail,
    required this.action,
    required this.open,
    this.extra = '',
    this.progress,
    this.active = false,
    this.warning = false,
    this.quotaHint,
  });

  final String label, value, detail, action, extra;
  final VoidCallback? open;
  final double? progress;
  final bool active, warning;
  final String? quotaHint;

  @override
  Widget build(BuildContext context) {
    final n = NeuTheme.of(context);
    final text = Theme.of(context).textTheme;
    final dark = n.isDark;
    final compact = MediaQuery.sizeOf(context).width < 760;
    // 思源黑体旧字形首数字左边距光学补偿（千分 em）；支持带空格单位（104.56 GB）与紧贴百分号（72%）。
    const bearing = [47, 86, 38, 28, 20, 27, 53, 49, 46, 43];
    final number = RegExp(r'^[0-9.]+(?=( |%))').firstMatch(value)?.group(0);
    final shift = number == null
        ? 0.0
        : 1.0 - bearing[int.parse(number[0])] * (compact ? 42 : 48) / 1000;
    final inset = compact ? 16.0 : WorkspaceSpacing.sideInset;
    final base = warning ? Color.lerp(n.surface, n.warning, .09)! : n.surface;

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: warning
              ? n.warning.withValues(alpha: 0.35)
              : n.hairlineBorder.withValues(alpha: dark ? 0.9 : 0.72),
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color.lerp(base, n.textPrimary, dark ? .05 : .018)!,
            base,
            Color.lerp(base, n.chromeSurface, .42)!,
          ],
        ),
        boxShadow: n.extrudedShadows,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: inset,
          vertical: WorkspaceGrid.topInset,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            ConstrainedBox(
              constraints: BoxConstraints(
                minHeight:
                    WorkspaceGrid.slot(context, WorkspaceGrid.heading, 16),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.labelLarge?.copyWith(
                              fontSize: 13.5,
                              color: warning ? n.warning : n.textSecondary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        if (quotaHint != null) ...<Widget>[
                          const SizedBox(width: 2),
                          Tooltip(
                            message: quotaHint!,
                            triggerMode: TooltipTriggerMode.tap,
                            child: Semantics(
                              button: true,
                              label: '配额口径说明：$quotaHint',
                              child: InkResponse(
                                onTap: () => NeuToast.info(context, quotaHint!),
                                radius: 14,
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: AppSvgIcon(
                                    AppIconGlyph.about,
                                    size: 13.5,
                                    color: n.slateMuted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (open != null)
                    WorkspaceLinkAction(
                      label: action,
                      onPressed: open!,
                    ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: compact ? 56 : 62,
              ),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Transform.translate(
                    offset: Offset(shift, 0),
                    child: Text.rich(
                      TextSpan(
                        text: number ?? value,
                        children: <InlineSpan>[
                          if (number != null)
                            TextSpan(
                              text: value.substring(number.length).startsWith('%')
                                  ? '%'
                                  : ' ${value.substring(number.length).trim()}',
                              style: TextStyle(
                                fontSize: compact ? 19 : 21,
                                fontWeight: FontWeight.w500,
                                color: n.textSecondary,
                                letterSpacing: 0,
                              ),
                            ),
                        ],
                      ),
                      style: TextStyle(
                        fontSize: number != null
                            ? (compact ? 42 : 48)
                            : (compact ? 22 : 28),
                        letterSpacing: number == null ? 0 : -1.0,
                        height: 1.1,
                        leadingDistribution: TextLeadingDistribution.even,
                        color: n.textPrimary,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            if (progress != null) ...<Widget>[
              NeuProgressBar(
                value: progress!,
                active: active,
                showPercentage: false,
                height: 5,
                fillColor: warning ? n.warning : n.accent,
                trackColor: n.textPrimary.withValues(alpha: .13),
              ),
              const SizedBox(height: 12),
            ],
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 22),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      detail,
                      style: text.bodySmall?.copyWith(
                        color: n.textPrimary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  if (extra.isNotEmpty) ...<Widget>[
                    const SizedBox(width: 8),
                    Text(
                      extra,
                      style: text.labelMedium?.copyWith(
                        color: n.textSecondary,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// 总览 / 设备行。
// 修复旧版缺陷：
// 1. 不再在悬停或触控分支用“发送/桌面”覆盖在线状态——状态点与“在线/离线”文字始终常驻可读；
// 2. 点击设备名进入该设备的详情面板（按 deviceId 传递）；
// 3. 桌面悬停/聚焦时在独立尾槽补出“发送”与显式“···”更多菜单，窄屏直接保留“···”菜单，
//    无需先悬停即可区分在线状态并选择发送或申请连接桌面。
class _PeerRow extends StatefulWidget {
  const _PeerRow({
    required this.bridge,
    required this.peer,
    required this.onInspect,
    required this.onSend,
  });

  final LanVaultBridge bridge;
  final PairedPeerModel peer;
  final VoidCallback onInspect;
  final VoidCallback onSend;

  @override
  State<_PeerRow> createState() => _PeerRowState();
}

class _PeerRowState extends State<_PeerRow> {
  bool _hover = false;
  bool _focus = false;

  bool get _canConnectDesktop =>
      widget.peer.online &&
      widget.peer.osType.toLowerCase().contains('windows');

  void _openDesktop() {
    Navigator.of(context).push(
      NeuSlidePageRoute<void>(
        builder: (_) => DesktopViewer(bridge: widget.bridge, peer: widget.peer),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final peer = widget.peer;
    final n = NeuTheme.of(context);
    final text = Theme.of(context).textTheme;
    final wide = MediaQuery.sizeOf(context).width >= NeuTokens.breakpointWide;
    final revealQuick = wide && (_hover || _focus);

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (v) => setState(() => _focus = v),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: n.dividerSubtle)),
          ),
          child: LightSurface(
            radius: 8,
            child: AnimatedContainer(
              duration: NeuMotion.resolvePress(context),
              constraints: BoxConstraints(
                minHeight:
                    WorkspaceGrid.slot(context, WorkspaceGrid.peerRow, 14),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              decoration: BoxDecoration(
                color: _hover
                    ? n.textPrimary.withValues(alpha: n.isDark ? 0.05 : 0.03)
                    : Colors.transparent,
                borderRadius: const BorderRadius.all(Radius.circular(8)),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: InkWell(
                      borderRadius: const BorderRadius.all(Radius.circular(6)),
                      hoverColor: Colors.transparent,
                      onTap: widget.onInspect,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: <Widget>[
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color:
                                    peer.online ? n.healthy : n.controlOutline,
                              ),
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                peer.deviceName,
                                style: text.titleSmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  // 在线/离线状态始终可见，不被操作按钮替换。
                  Text(
                    peer.presenceLabel,
                    style: text.labelMedium?.copyWith(
                      color: peer.online ? n.healthyAlt : n.textSecondary,
                      fontWeight:
                          peer.online ? FontWeight.w500 : FontWeight.w400,
                    ),
                  ),
                  const SizedBox(width: 6),
                  // 宽屏预留稳定快捷槽位，悬停/聚焦显露「发送」时不挤压左侧在线状态或设备名跳动。
                  if (wide)
                    SizedBox(
                      width: 52,
                      child: revealQuick
                          ? Align(
                              alignment: Alignment.centerRight,
                              child: NeuButton(
                                size: ControlSize.small,
                                label: '发送',
                                onPressed: widget.onSend,
                              ),
                            )
                          : null,
                    ),
                  PopupMenuButton<String>(
                    tooltip: '${peer.deviceName} 更多操作',
                    padding: EdgeInsets.zero,
                    constraints: BoxConstraints(
                      minWidth: wide ? 32 : NeuTokens.minMobileTouchTarget,
                      minHeight: wide ? 32 : NeuTokens.minMobileTouchTarget,
                    ),
                    icon: AppSvgIcon(
                      AppIconGlyph.more,
                      size: 16,
                      color: _hover || !wide ? n.textSecondary : n.slateMuted,
                    ),
                    onSelected: (action) {
                      if (action == 'inspect') {
                        widget.onInspect();
                      } else if (action == 'send') {
                        widget.onSend();
                      } else if (action == 'desktop') {
                        _openDesktop();
                      }
                    },
                    itemBuilder: (_) => <PopupMenuEntry<String>>[
                      const PopupMenuItem<String>(
                        value: 'inspect',
                        child: Text('查看设备详情'),
                      ),
                      const PopupMenuItem<String>(
                        value: 'send',
                        child: Text('发送文件或消息'),
                      ),
                      if (_canConnectDesktop)
                        const PopupMenuItem<String>(
                          value: 'desktop',
                          child: Text('申请连接桌面'),
                        ),
                    ],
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
