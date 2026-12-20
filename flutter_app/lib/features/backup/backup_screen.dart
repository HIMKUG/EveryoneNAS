import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/lanvault_bridge.dart';
import '../../bridge/system_env_helper.dart';
import '../../theme/nav_icons.dart';
import '../../theme/neu_theme.dart';
import '../../theme/neu_toast.dart';
import '../../widgets/workspace_controls.dart';
import '../snapshots/snapshots_screen.dart';

// 备份页（含本机备份任务、设备组同步、备份位置与嵌入式历史版本/校验入口）。
// 主任务：管理哪些本机目录参与备份、就地切换单条规则调度策略（实时/每日/手动）、
// 控制单条开关或全局暂停策略，并核对聚合同步进度。
// 交互边界：
// 1. 调度计划使用带下拉箭头的 WorkspaceActionTrigger，区别于静态状态徽章；
// 2. 全局暂停影响所有监听/重连/心跳，与单条规则开关严格分层展示；
// 3. 实时进度明确标注为“聚合进度”，不误归于单条规则。
class BackupScreen extends StatefulWidget {
  const BackupScreen({
    super.key,
    required this.bridge,
    this.subTabNotifier,
    this.inspectRuleIdNotifier,
  });

  final LanVaultBridge bridge;
  final ValueNotifier<int>? subTabNotifier;
  final ValueNotifier<String?>? inspectRuleIdNotifier;

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  static const List<WorkspaceMenuChoice<String>> _scheduleChoices =
      <WorkspaceMenuChoice<String>>[
    WorkspaceMenuChoice<String>(
      value: 'realtime',
      label: '实时 · 增量',
      subtitle: '检测到文件变化后自动增量上传',
    ),
    WorkspaceMenuChoice<String>(
      value: 'daily',
      label: '每日 · 增量',
      subtitle: '按每日计划执行一次增量扫描',
    ),
    WorkspaceMenuChoice<String>(
      value: 'manual',
      label: '手动',
      subtitle: '仅在手动点击“立即扫描”时备份',
    ),
  ];

  int _subTab = 0;
  int _subTabSlideDirection = 1;
  String? _selectedRuleId;
  List<SyncRuleModel> _folders = const <SyncRuleModel>[];
  List<GroupRuleViewModel> _groupRules = const <GroupRuleViewModel>[];
  List<DeviceGroupViewModel> _deviceGroups = const <DeviceGroupViewModel>[];
  List<MirrorRootModel> _mirrorRoots = const <MirrorRootModel>[];
  List<PairedPeerModel> _pairedPeers = const <PairedPeerModel>[];

  final Set<String> _scanningRuleIds = <String>{};
  final Set<String> _togglingRuleIds = <String>{};
  final Set<String> _schedulingRuleIds = <String>{};
  final Set<String> _syncingGroupRuleIds = <String>{};
  final Set<String> _togglingGroupRuleIds = <String>{};
  final Set<String> _previewingGroupRuleIds = <String>{};

  final ValueNotifier<SyncProgressEvent?> _latestSyncNotifier =
      ValueNotifier<SyncProgressEvent?>(null);
  DateTime _lastSyncNotifyAt = DateTime.fromMillisecondsSinceEpoch(0);
  StreamSubscription<SyncProgressEvent>? _syncSub;

  /// 后端在所选目录下自动创建的隔离根（`<所选目录>/everyonenasbackup`）。
  String _primaryRoot = '';
  String? _fallbackRoot;

  bool _loading = true;
  bool _hasLoadedOnce = false;
  bool _loadFailed = false;
  bool _savingTargets = false;

  bool _syncPaused = false;
  bool _togglingGlobalPause = false;

  final TextEditingController _primaryDirController = TextEditingController();
  final TextEditingController _fallbackDirController = TextEditingController();
  late final Listenable _targetControllersListenable;

  @override
  void initState() {
    super.initState();
    if (widget.subTabNotifier != null) {
      _subTab = widget.subTabNotifier!.value.clamp(0, 6);
      widget.subTabNotifier!.addListener(_onExternalSubTab);
    }
    widget.inspectRuleIdNotifier?.addListener(_onExternalInspectRule);
    _targetControllersListenable = Listenable.merge(<Listenable>[
      _primaryDirController,
      _fallbackDirController,
    ]);
    _loadData();
    _subscribeSync();
  }

  @override
  void dispose() {
    widget.subTabNotifier?.removeListener(_onExternalSubTab);
    widget.inspectRuleIdNotifier?.removeListener(_onExternalInspectRule);
    _syncSub?.cancel();
    _latestSyncNotifier.dispose();

    _primaryDirController.dispose();
    _fallbackDirController.dispose();
    super.dispose();
  }

  void _onExternalInspectRule() {
    final ruleId = widget.inspectRuleIdNotifier?.value;
    if (ruleId == null || !mounted) return;
    widget.inspectRuleIdNotifier?.value = null;
    setState(() {
      _selectedRuleId = ruleId;
      _setSubTab(0);
    });
    final match = _folders.where((f) => f.ruleId == ruleId).firstOrNull;
    if (match != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_inspectRule(match));
      });
    }
  }

  void _subscribeSync() {
    try {
      _syncSub = widget.bridge.subscribeSyncProgress().listen(
        (event) {
          if (!mounted) return;
          final now = DateTime.now();
          final prev = _latestSyncNotifier.value;
          final statusChanged = prev == null || prev.status != event.status;
          if (statusChanged ||
              now.difference(_lastSyncNotifyAt).inMilliseconds >= 150) {
            _lastSyncNotifyAt = now;
            _latestSyncNotifier.value = event;
          }
        },
        onError: (Object err) {
          if (!mounted) return;
          NeuToast.error(
            context,
            '同步进度监听异常：${LanVaultBridge.formatUserError(err)}',
          );
        },
      );
    } catch (err) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          NeuToast.error(
            context,
            '连接同步事件流失败：${LanVaultBridge.formatUserError(err)}',
          );
        }
      });
    }
  }

  Future<void> _loadData() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait<Object>(<Future<Object>>[
        widget.bridge.listSyncRules(),
        widget.bridge.getBackupStorageConfig(),
        widget.bridge.getSyncPaused(),
        widget.bridge.listGroupRules(),
        widget.bridge.listDeviceGroups(),
        widget.bridge.listMirrorRoots(),
        widget.bridge.refreshPairedPeers(),
      ]);
      if (!mounted) return;
      final rules = results[0] as List<SyncRuleModel>;
      final storage = results[1] as BackupStorageConfigModel;
      final paused = results[2] as bool;
      final groupRules = results[3] as List<GroupRuleViewModel>;
      final deviceGroups = results[4] as List<DeviceGroupViewModel>;
      final mirrorRoots = results[5] as List<MirrorRootModel>;
      final pairedPeers = results[6] as List<PairedPeerModel>;
      setState(() {
        _folders = rules;
        _primaryDirController.text = storage.primaryDir;
        _fallbackDirController.text = storage.fallbackDir ?? '';
        _primaryRoot = storage.primaryRoot;
        _fallbackRoot = storage.fallbackRoot;
        _syncPaused = paused;
        _groupRules = groupRules;
        _deviceGroups = deviceGroups;
        _mirrorRoots = mirrorRoots;
        _pairedPeers = pairedPeers;
        _loading = false;
        _hasLoadedOnce = true;
        _loadFailed = false;
      });
      if (_selectedRuleId != null &&
          !rules.any((r) => r.ruleId == _selectedRuleId)) {
        setState(() => _selectedRuleId = null);
      }
      if (widget.inspectRuleIdNotifier?.value != null) {
        _onExternalInspectRule();
      }
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = !_hasLoadedOnce;
      });
      NeuToast.error(
        context,
        '加载备份配置失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  Future<void> _openCreateTaskDialog() async {
    final created = await showNeuDialog<bool>(
      context: context,
      builder: (dialogContext) => _CreateBackupTaskDialog(
        bridge: widget.bridge,
        existingRules: _folders,
      ),
    );
    if (created == true && mounted) {
      await _loadData();
    }
  }

  Future<void> _openRegisterMirrorRootDialog() async {
    final pathController = TextEditingController();
    final nameController = TextEditingController();
    var submitting = false;
    var changed = false;

    final registered = await showNeuDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return NeuDialog(
              title: '登记本机镜像目录',
              showCloseButton: !submitting,
              subtitle: '指定允许镜像写入的本机位置，请选择真实目录。',
              maxWidth: 480,
              actions: <Widget>[
                NeuButton(
                  label: changed ? '完成' : '取消',
                  semanticLabel: changed ? '完成镜像目录管理' : '取消登记镜像目录',
                  onPressed: submitting
                      ? null
                      : () => Navigator.of(dialogContext).pop(changed),
                ),
                NeuButton(
                  label: '登记镜像目录',
                  icon: Icons.verified_outlined,
                  tone: NeuButtonTone.primary,
                  loading: submitting,
                  semanticLabel: '确认登记本机镜像目录',
                  onPressed: () async {
                    final path = pathController.text.trim();
                    if (path.isEmpty) {
                      NeuToast.warning(dialogContext, '请先选择或输入本机目录路径');
                      return;
                    }
                    setDialogState(() => submitting = true);
                    try {
                      await widget.bridge.registerMirrorRoot(
                        canonicalPath: path,
                        displayName: nameController.text.trim(),
                      );
                      if (!dialogContext.mounted) return;
                      Navigator.of(dialogContext).pop(true);
                    } catch (err) {
                      if (!dialogContext.mounted) return;
                      setDialogState(() => submitting = false);
                      NeuToast.error(
                        dialogContext,
                        '登记失败：${LanVaultBridge.formatUserError(err)}',
                      );
                    }
                  },
                ),
              ],
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Expanded(
                        child: NeuInsetField(
                          controller: pathController,
                          label: '镜像写入位置',
                          hint: Platform.isAndroid
                              ? '/storage/emulated/0/LanVaultMirror'
                              : r'D:\LanVaultMirror',
                          prefixIcon: Icons.folder_special_outlined,
                        ),
                      ),
                      const SizedBox(width: NeuSpace.sm),
                      NeuButton(
                        label: '浏览',
                        icon: Icons.folder_open_rounded,
                        semanticLabel: '浏览选择本机镜像目录',
                        onPressed: () async {
                          final picked = await widget.bridge.pickDirectory(
                            description: '选择要登记为镜像目标的本机文件夹',
                          );
                          if (picked != null && dialogContext.mounted) {
                            setDialogState(() => pathController.text = picked);
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  NeuInsetField(
                    controller: nameController,
                    label: '显示名称（可选）',
                    hint: '例如：工作站镜像盘',
                    prefixIcon: Icons.label_outline_rounded,
                  ),
                  if (_mirrorRoots
                      .where((r) => r.isActive)
                      .isNotEmpty) ...<Widget>[
                    const SizedBox(height: 16),
                    Text(
                      '已登记的镜像目录',
                      style: Theme.of(dialogContext).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 8),
                    for (final root
                        in _mirrorRoots.where((r) => r.isActive)) ...<Widget>[
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    root.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(dialogContext)
                                        .textTheme
                                        .bodyMedium,
                                  ),
                                  Text(
                                    root.canonicalRoot,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(dialogContext)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            NeuButton(
                              label: '撤销',
                              tone: NeuButtonTone.danger,
                              semanticLabel: '撤销镜像目录 ${root.label}',
                              onPressed: submitting
                                  ? null
                                  : () async {
                                      final confirmed =
                                          await confirmDestructive(
                                        dialogContext,
                                        title: '撤销镜像目录「${root.label}」',
                                        body:
                                            '撤销后该目录将不再允许作为镜像同步写入目标，已有本地文件不会被删除。',
                                        confirmLabel: '确认撤销',
                                      );
                                      if (!confirmed ||
                                          !dialogContext.mounted) {
                                        return;
                                      }
                                      setDialogState(() => submitting = true);
                                      try {
                                        await widget.bridge.revokeMirrorRoot(
                                            root.mirrorRootId);
                                        if (!dialogContext.mounted) return;
                                        changed = true;
                                        setDialogState(() {
                                          submitting = false;
                                          _mirrorRoots = _mirrorRoots
                                              .where((r) =>
                                                  r.mirrorRootId !=
                                                  root.mirrorRootId)
                                              .toList(growable: false);
                                        });
                                        NeuToast.info(
                                          dialogContext,
                                          '已撤销镜像目录「${root.label}」',
                                        );
                                      } catch (err) {
                                        if (!dialogContext.mounted) return;
                                        setDialogState(
                                            () => submitting = false);
                                        NeuToast.error(
                                          dialogContext,
                                          '撤销失败：${LanVaultBridge.formatUserError(err)}',
                                        );
                                      }
                                    },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            );
          },
        );
      },
    );

    pathController.dispose();
    nameController.dispose();
    if (registered == true && mounted) {
      NeuToast.success(context, '镜像目录列表已更新');
      await _loadData();
    }
  }

  Future<void> _openGroupRuleDialog({GroupRuleViewModel? editing}) async {
    if (_deviceGroups.isEmpty) {
      NeuToast.warning(context, '请先在“设备”页创建至少一个设备组');
      return;
    }

    final saved = await showNeuDialog<bool>(
      context: context,
      builder: (dialogContext) => _GroupRuleEditorDialog(
        bridge: widget.bridge,
        deviceGroups: _deviceGroups,
        mirrorRoots: _mirrorRoots,
        pairedPeers: _pairedPeers,
        editing: editing,
      ),
    );
    if (saved == true && mounted) {
      await _loadData();
    }
  }

  Future<bool> _showMirrorPreviewDialog(
    GroupSyncRuleModel rule, {
    required bool requireConfirmToEnable,
  }) async {
    if (_previewingGroupRuleIds.contains(rule.ruleId)) return false;
    setState(() => _previewingGroupRuleIds.add(rule.ruleId));
    List<MirrorPreviewModel> previews;
    try {
      previews = await widget.bridge.previewGroupRule(rule.ruleId);
    } catch (err) {
      if (mounted) {
        setState(() => _previewingGroupRuleIds.remove(rule.ruleId));
        NeuToast.error(
          context,
          '生成变更预览失败：${LanVaultBridge.formatUserError(err)}',
        );
      }
      return false;
    }
    if (!mounted) return false;
    setState(() => _previewingGroupRuleIds.remove(rule.ruleId));

    final confirmed = await showNeuDialog<bool>(
      context: context,
      builder: (dialogContext) => _MirrorPreviewDialog(
        ruleName: rule.name,
        isMirrorMode: rule.isMirrorSync,
        previews: previews,
        pairedPeers: _pairedPeers,
        requireConfirmToEnable: requireConfirmToEnable,
      ),
    );
    return confirmed == true;
  }

  Future<void> _toggleGroupRule(
    GroupRuleViewModel view,
    bool nextEnabled,
  ) async {
    final rule = view.rule;
    if (_togglingGroupRuleIds.contains(rule.ruleId)) return;

    // 启用镜像同步规则前必须先执行并确认变更预览。
    if (nextEnabled && rule.isMirrorSync) {
      final confirmed = await _showMirrorPreviewDialog(
        rule,
        requireConfirmToEnable: true,
      );
      if (!confirmed || !mounted) return;
    }

    setState(() => _togglingGroupRuleIds.add(rule.ruleId));
    try {
      await widget.bridge.toggleGroupRule(
        ruleId: rule.ruleId,
        enabled: nextEnabled,
      );
      if (!mounted) return;
      setState(() => _togglingGroupRuleIds.remove(rule.ruleId));
      NeuToast.success(
        context,
        '组规则「${rule.name}」已${nextEnabled ? '启用' : '停用'}',
      );
      await _loadData();
    } catch (err) {
      if (!mounted) return;
      setState(() => _togglingGroupRuleIds.remove(rule.ruleId));
      NeuToast.error(
        context,
        '切换组规则状态失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  Future<void> _triggerGroupRuleSync(GroupRuleViewModel view) async {
    final rule = view.rule;
    if (_syncingGroupRuleIds.contains(rule.ruleId)) return;
    setState(() => _syncingGroupRuleIds.add(rule.ruleId));
    try {
      final outcome = await widget.bridge.triggerGroupRuleSync(rule.ruleId);
      if (!mounted) return;
      setState(() => _syncingGroupRuleIds.remove(rule.ruleId));
      final okCount = outcome.bindings
          .where((b) => b.status == 'synced' || b.status == 'ok')
          .length;
      NeuToast.success(
        context,
        '规则「${rule.name}」已扫描 ${outcome.scannedEntries} 项，$okCount/${outcome.bindings.length} 个目标同步完成',
      );
      await _loadData();
    } catch (err) {
      if (!mounted) return;
      setState(() => _syncingGroupRuleIds.remove(rule.ruleId));
      NeuToast.error(
        context,
        '触发组规则同步失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  Future<void> _deleteGroupRule(GroupRuleViewModel view) async {
    final confirmed = await confirmDestructive(
      context,
      title: '删除组规则「${view.rule.name}」',
      body: '该规则的绑定目标会一并停用，已归档的历史版本保留在目标设备上。此操作不可撤销。',
    );
    if (!confirmed || !mounted) return;
    try {
      await widget.bridge.deleteGroupRule(view.rule.ruleId);
      if (!mounted) return;
      NeuToast.info(context, '已删除组规则「${view.rule.name}」');
      await _loadData();
    } catch (err) {
      if (!mounted) return;
      NeuToast.error(
        context,
        '删除组规则失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  String _resolveDeviceName(String deviceId) {
    for (final peer in _pairedPeers) {
      if (peer.deviceId == deviceId) {
        return peer.deviceName.trim().isEmpty
            ? peer.deviceId
            : peer.deviceName.trim();
      }
    }
    return deviceId;
  }

  (String, NeuStatusTone) _bindingStatusMeta(RuleTargetBindingModel binding) {
    if (!binding.enabled || binding.isRevoked) {
      return ('已停用', NeuStatusTone.neutral);
    }
    if (binding.needsBindingConfirm) {
      return ('待确认绑定', NeuStatusTone.warning);
    }
    return switch (binding.status.toLowerCase()) {
      'synced' || 'ok' || 'up_to_date' => ('已同步', NeuStatusTone.healthy),
      'blocked' || 'conflict' || 'error' => ('阻塞', NeuStatusTone.danger),
      'disabled' => ('已停用', NeuStatusTone.neutral),
      'needs_confirm' || 'pending_confirm' => ('待确认绑定', NeuStatusTone.warning),
      _ => ('离线待同步', NeuStatusTone.accent),
    };
  }

  Future<void> _toggleGlobalPause() async {
    if (_togglingGlobalPause) return;
    setState(() => _togglingGlobalPause = true);
    try {
      final applied = await widget.bridge.setSyncPaused(!_syncPaused);
      if (!mounted) return;
      setState(() {
        _syncPaused = applied;
        _togglingGlobalPause = false;
      });
      NeuToast.info(context, applied ? '已全局暂停自动备份' : '已恢复自动备份监听');
    } catch (err) {
      if (!mounted) return;
      setState(() => _togglingGlobalPause = false);
      NeuToast.error(
        context,
        '切换全局暂停失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  Future<void> _changeRuleSchedule(
    SyncRuleModel folder,
    String scheduleMode,
  ) async {
    if (_schedulingRuleIds.contains(folder.ruleId) ||
        folder.scheduleMode == scheduleMode) {
      return;
    }
    setState(() => _schedulingRuleIds.add(folder.ruleId));
    try {
      final applied = await widget.bridge.setSyncRuleSchedule(
        ruleId: folder.ruleId,
        scheduleMode: scheduleMode,
      );
      if (!mounted) return;
      setState(() {
        _schedulingRuleIds.remove(folder.ruleId);
        _folders = _folders
            .map(
              (r) => r.ruleId == folder.ruleId
                  ? r.copyWith(scheduleMode: applied)
                  : r,
            )
            .toList(growable: false);
      });
      NeuToast.success(context,
          '已将「${SystemEnvHelper.folderDisplayName(folder.localDir)}」调整为 ${_scheduleLabel(applied)}');
    } catch (err) {
      if (!mounted) return;
      setState(() => _schedulingRuleIds.remove(folder.ruleId));
      NeuToast.error(
        context,
        '更新调度策略失败（已保持原计划）：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  String _scheduleLabel(String mode) => switch (mode) {
        'daily' => '每日 · 增量',
        'manual' => '手动',
        _ => '实时 · 增量',
      };

  // 单条备份规则检查器：点击任务行或从总览跳转时打开，展示完整可复制路径、
  // 目标存储池、独立开关与全局暂停区别说明、就地调度切换及危险删除分区。
  Future<void> _inspectRule(SyncRuleModel initial) async {
    setState(() => _selectedRuleId = initial.ruleId);
    final displayName = SystemEnvHelper.folderDisplayName(initial.localDir);

    final vaults = Future.sync(widget.bridge.listVaults)
        .onError((Object _, StackTrace stack) => const <VaultSummaryModel>[]);
    await showInspector<void>(context, displayName, (ctx) {
      return StatefulBuilder(
        builder: (ctx, setInspectorState) {
          final current =
              _folders.where((r) => r.ruleId == initial.ruleId).firstOrNull ??
                  initial;
          final n = NeuTheme.of(ctx);
          final t = Theme.of(ctx).textTheme;
          final isScheduling = _schedulingRuleIds.contains(current.ruleId);
          final isToggling = _togglingRuleIds.contains(current.ruleId);
          final isScanning = _scanningRuleIds.contains(current.ruleId);

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: <Widget>[
                  NeuStatusBadge(
                    label: current.enabled ? '规则已启用' : '规则已暂停',
                    tone: current.enabled
                        ? NeuStatusTone.healthy
                        : NeuStatusTone.neutral,
                  ),
                  if (_syncPaused)
                    const NeuStatusBadge(
                      label: '全局自动备份已暂停',
                      tone: NeuStatusTone.warning,
                    ),
                ],
              ),
              const SizedBox(height: 16),
              if (_syncPaused) ...<Widget>[
                const WorkspaceStatusBanner(
                  tone: NeuStatusTone.warning,
                  message: '全局自动备份处于暂停状态时，即使本条规则已启用也不会自动触发扫描。',
                ),
                const SizedBox(height: 16),
              ],
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('本地来源路径', style: t.labelMedium),
                        const SizedBox(height: 4),
                        SelectableText(current.localDir, style: t.bodyMedium),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  NeuButton(
                    size: ControlSize.small,
                    label: '复制',
                    onPressed: () async {
                      await Clipboard.setData(
                          ClipboardData(text: current.localDir));
                      if (ctx.mounted) NeuToast.success(ctx, '已复制源文件夹路径');
                    },
                  ),
                ],
              ),
              const SizedBox(height: 14),
              FutureBuilder<List<VaultSummaryModel>>(
                future: vaults,
                builder: (_, snapshot) {
                  final id = current.targetVaultId;
                  final match =
                      snapshot.data?.where((v) => v.vaultId == id).firstOrNull;
                  return NeuKeyValueRow(
                      label: '目标存储池',
                      value: match?.name ??
                          (id == 'default' ? '默认存储池' : '存储池 ID：$id'));
                },
              ),
              NeuKeyValueRow(
                label: '规则编号',
                value: current.ruleId,
              ),
              Divider(height: 24, color: n.dividerSubtle),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('备份计划', style: t.titleSmall),
                        const SizedBox(height: 2),
                        Text('更改后立即写入本机备份策略', style: t.bodySmall),
                      ],
                    ),
                  ),
                  WorkspaceActionTrigger<String>(
                    value: current.scheduleMode,
                    label: current.scheduleLabel,
                    loading: isScheduling,
                    choices: _scheduleChoices,
                    onSelected: (mode) async {
                      final pending = _changeRuleSchedule(current, mode);
                      setInspectorState(() {});
                      await pending;
                      if (ctx.mounted) setInspectorState(() {});
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              NeuSwitch(
                title: '启用此备份规则',
                subtitle: '关闭后仅停用当前文件夹，不影响其他备份任务。',
                value: current.enabled,
                onChanged: isToggling
                    ? null
                    : (val) async {
                        final pending = _toggleRule(current, val);
                        setInspectorState(() {});
                        await pending;
                        if (ctx.mounted) setInspectorState(() {});
                      },
              ),
              const SizedBox(height: 18),
              NeuButton(
                label: isScanning ? '正在触发扫描…' : '立即增量扫描',
                icon: Icons.play_arrow_rounded,
                tone: NeuButtonTone.primary,
                loading: isScanning,
                expanded: true,
                onPressed: isScanning
                    ? null
                    : () async {
                        final pending = _triggerRuleScan(current);
                        setInspectorState(() {});
                        await pending;
                        if (ctx.mounted) setInspectorState(() {});
                      },
              ),
              const SizedBox(height: 20),
              Divider(height: 1, color: n.dividerSubtle),
              const SizedBox(height: 16),
              NeuButton(
                label: '删除备份任务',
                icon: Icons.delete_outline_rounded,
                tone: NeuButtonTone.danger,
                onPressed: () {
                  Navigator.pop(ctx);
                  _removeFolder(current);
                },
              ),
            ],
          );
        },
      );
    });
  }

  Future<void> _toggleRule(SyncRuleModel folder, bool nextEnabled) async {
    if (_togglingRuleIds.contains(folder.ruleId)) return;
    setState(() => _togglingRuleIds.add(folder.ruleId));
    try {
      final applied = await widget.bridge.toggleSyncRule(
        ruleId: folder.ruleId,
        enabled: nextEnabled,
      );
      if (!mounted) return;
      setState(() {
        _togglingRuleIds.remove(folder.ruleId);
        _folders = _folders
            .map(
              (r) =>
                  r.ruleId == folder.ruleId ? r.copyWith(enabled: applied) : r,
            )
            .toList(growable: false);
      });
      NeuToast.success(
        context,
        '${SystemEnvHelper.folderDisplayName(folder.localDir)} 已${applied ? '启用' : '暂停'}',
      );
    } catch (err) {
      if (!mounted) return;
      setState(() => _togglingRuleIds.remove(folder.ruleId));
      NeuToast.error(
        context,
        '切换任务状态失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  Future<void> _triggerRuleScan(SyncRuleModel folder) async {
    if (_scanningRuleIds.contains(folder.ruleId)) return;
    setState(() => _scanningRuleIds.add(folder.ruleId));
    try {
      await widget.bridge.triggerIncrementalScan(folder.ruleId);
      if (!mounted) return;
      setState(() => _scanningRuleIds.remove(folder.ruleId));
      NeuToast.success(
        context,
        '已触发 ${SystemEnvHelper.folderDisplayName(folder.localDir)} 增量扫描',
      );
    } catch (err) {
      if (!mounted) return;
      setState(() => _scanningRuleIds.remove(folder.ruleId));
      NeuToast.error(
        context,
        '触发扫描失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  Future<void> _removeFolder(SyncRuleModel folder) async {
    final confirmed = await confirmDestructive(
      context,
      title: '删除备份任务',
      body:
          '将停止对 ${SystemEnvHelper.folderDisplayName(folder.localDir)} 的自动备份保护，'
          '已在目标设备上的历史快照不受影响。此操作不可撤销。',
    );
    if (!confirmed || !mounted) return;
    try {
      await widget.bridge.deleteSyncRule(folder.ruleId);
      final updated = await widget.bridge.listSyncRules();
      if (!mounted) return;
      setState(() => _folders = updated);
      NeuToast.info(
        context,
        '已移除 ${SystemEnvHelper.folderDisplayName(folder.localDir)}',
      );
    } catch (err) {
      if (!mounted) return;
      NeuToast.error(context, '移除失败：${LanVaultBridge.formatUserError(err)}');
    }
  }

  Future<void> _pickTargetDirectory({required bool isPrimary}) async {
    try {
      final picked = await widget.bridge.pickDirectory(
        description: isPrimary ? '选择主备份文件夹' : '选择备用备份文件夹（需与主备份位于不同存储卷）',
      );
      if (picked == null || !mounted) return;

      if (!isPrimary) {
        final primaryDrive =
            SystemEnvHelper.extractDriveKey(_primaryDirController.text);
        final fallbackDrive = SystemEnvHelper.extractDriveKey(picked);
        if (primaryDrive != null &&
            fallbackDrive != null &&
            primaryDrive == fallbackDrive) {
          NeuToast.warning(
            context,
            '备用备份文件夹不能与主备份在同一存储卷（当前同为 $primaryDrive）',
          );
          return;
        }
      }

      if (isPrimary) {
        _primaryDirController.text = picked;
      } else {
        _fallbackDirController.text = picked;
      }
    } catch (err) {
      if (!mounted) return;
      NeuToast.error(
        context,
        '打开文件夹选择器失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  Future<void> _saveBackupTargets() async {
    final primary = _primaryDirController.text.trim();
    final fallback = _fallbackDirController.text.trim();

    if (primary.isEmpty) {
      NeuToast.warning(context, '请先选择主备份文件夹');
      return;
    }

    if (fallback.isNotEmpty) {
      final primaryDrive = SystemEnvHelper.extractDriveKey(primary);
      final fallbackDrive = SystemEnvHelper.extractDriveKey(fallback);
      if (primaryDrive != null &&
          fallbackDrive != null &&
          primaryDrive == fallbackDrive) {
        NeuToast.warning(
          context,
          '主备份与备用备份不能位于同一存储卷（同为 $primaryDrive）',
        );
        return;
      }
    }

    setState(() => _savingTargets = true);
    try {
      final applied = await widget.bridge.setBackupStorageConfig(
        primaryDir: primary,
        fallbackDir: fallback.isEmpty ? null : fallback,
      );
      if (!mounted) return;
      setState(() {
        _savingTargets = false;
        _primaryRoot = applied.primaryRoot;
        _fallbackRoot = applied.fallbackRoot;
      });
      NeuToast.success(
        context,
        applied.primaryRoot.isEmpty
            ? '备份存储位置已保存'
            : '备份存储位置已保存，数据将写入 ${SystemEnvHelper.folderDisplayName(applied.primaryRoot)} 隔离子目录',
      );
    } catch (err) {
      if (!mounted) return;
      setState(() => _savingTargets = false);
      NeuToast.error(context, '保存失败：${LanVaultBridge.formatUserError(err)}');
    }
  }

  String _syncTitle(SyncProgressEvent? sync) {
    if (sync == null || sync.status.isEmpty) return '等待备份任务';
    return switch (sync.status.toLowerCase()) {
      'idle' => '空闲待命',
      'up_to_date' => '所有目录已是最新',
      'completed' => '增量备份已完成',
      'scanning' => '正在扫描变更…',
      'syncing' || 'uploading' => '正在备份…',
      _ => sync.status,
    };
  }

  static const _sections = <int, String>{
    0: '备份任务',
    2: '设备组同步',
    3: '备份目录',
    1: '历史版本',
    4: '版本归档',
    5: '修复校验',
    6: '恢复记录',
  };

  @override
  void didUpdateWidget(covariant BackupScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.inspectRuleIdNotifier != widget.inspectRuleIdNotifier) {
      oldWidget.inspectRuleIdNotifier?.removeListener(_onExternalInspectRule);
      widget.inspectRuleIdNotifier?.addListener(_onExternalInspectRule);
    }
    if (oldWidget.subTabNotifier != widget.subTabNotifier) {
      oldWidget.subTabNotifier?.removeListener(_onExternalSubTab);
      widget.subTabNotifier?.addListener(_onExternalSubTab);
      _setSubTab(widget.subTabNotifier?.value.clamp(0, 6) ?? _subTab);
    }
  }

  void _setSubTab(int next) {
    if (next == _subTab) return;
    _subTabSlideDirection = next >= _subTab ? 1 : -1;
    _subTab = next;
  }

  void _onExternalSubTab() {
    if (!mounted || widget.subTabNotifier == null) return;
    final next = widget.subTabNotifier!.value.clamp(0, 6);
    if (next != _subTab) setState(() => _setSubTab(next));
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= NeuTokens.breakpointWide;
    final compact = !wide || widget.subTabNotifier == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (compact)
          Padding(
              padding: EdgeInsets.fromLTRB(
                  wide ? 24 : 16, wide ? 18 : 10, wide ? 24 : 16, 0),
              child: NeuDropdown<int>(
                label: '备份视图',
                prefixIcon: Icons.layers_outlined,
                value: _subTab,
                options: [
                  for (final item in _sections.entries)
                    NeuDropdownOption<int>(value: item.key, label: item.value)
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() => _setSubTab(value));
                  widget.subTabNotifier?.value = value;
                },
              )),
        Expanded(
          child: switch (_subTab) {
            0 || 2 || 3 => _buildTasksTab(context, wide),
            _ => SnapshotsScreen(
                bridge: widget.bridge,
                section: _subTab,
                viewSelector: _viewSelector(wide)),
          },
        ),
      ],
    );
  }

  Widget? _viewSelector(bool wide) {
    if (!wide ||
        widget.subTabNotifier == null ||
        !const [0, 1, 2, 4].contains(_subTab)) {
      return null;
    }
    return Row(children: [
      SizedBox(
          width: 258,
          child: NeuSegmentedControl<int>(
              semanticLabel: [1, 4].contains(_subTab) ? '历史版本' : '备份',
              value: _subTab,
              onChanged: (value) => widget.subTabNotifier!.value = value,
              segments: [1, 4].contains(_subTab)
                  ? const [
                      NeuSegment(value: 1, label: '备份快照'),
                      NeuSegment(value: 4, label: '文件版本')
                    ]
                  : const [
                      NeuSegment(value: 0, label: '备份任务'),
                      NeuSegment(value: 2, label: '设备组同步')
                    ])),
      const Spacer(),
      if ([1, 4].contains(_subTab))
        NeuButton(
            size: ControlSize.small,
            icon: Icons.restore_page_outlined,
            onPressed: () => showInspector<void>(
                context,
                '恢复记录',
                (ctx) => SnapshotsScreen(
                    bridge: widget.bridge, embedded: true, section: 6),
                scroll: false),
            label: '恢复记录')
      else
        NeuButton(
            size: ControlSize.small,
            icon: Icons.folder_open_outlined,
            onPressed: () => showInspector<void>(
                context,
                '备份位置',
                (ctx) => _buildStorageConfigCard(
                    ctx, MediaQuery.sizeOf(ctx).width >= 520,
                    inDrawer: true)),
            label: '备份位置'),
    ]);
  }

  Widget _buildTasksTab(BuildContext context, bool isWide) {
    return SingleChildScrollView(
      key: const PageStorageKey<String>('backup-tasks'),
      primary: false,
      padding: EdgeInsets.all(WorkspaceSpacing.page(context)),
      child: NeuPageContainer(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        NeuMotionSwitcher(
          child: KeyedSubtree(
            key: ValueKey<int>(_subTab),
            child: NeuPageHeader(
                title: isWide ? _sections[_subTab]! : null,
                subtitle: switch (_subTab) {
                  2 => '为一组设备设置差异备份或单向镜像。',
                  3 => '设置主备份位置，也可在另一块盘上留一份副本。',
                  _ =>
                    '${_folders.where((f) => f.enabled).length} 个文件夹已启用 · 共 ${_folders.length} 个任务',
                },
                actions: [
                  if (_subTab == 0)
                    NeuButton(
                        label: isWide ? '新建备份任务' : '新建任务',
                        semanticLabel: '新建备份任务',
                        icon: Icons.add_rounded,
                        tone: NeuButtonTone.primary,
                        onPressed: _openCreateTaskDialog)
                  else
                    IconButton(
                        tooltip: '刷新',
                        onPressed: _loading ? null : _loadData,
                        icon: const Icon(Icons.refresh_rounded, size: 19)),
                ]),
          ),
        ),
        if (_viewSelector(isWide) case final selector?) ...[
          const SizedBox(height: 16),
          KeyedSubtree(
            key: const ValueKey<String>('backup-view-selector'),
            child: selector,
          ),
        ],
        const SizedBox(height: 20),
        NeuSlideSwitcher(
          key: const ValueKey<String>('backup-tasks-slide'),
          direction: _subTabSlideDirection,
          child: KeyedSubtree(
            key: ValueKey<int>(_subTab),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (_subTab == 0) ...[
                  ValueListenableBuilder<SyncProgressEvent?>(
                    valueListenable: _latestSyncNotifier,
                    builder: (context, sync, _) =>
                        _buildBackupStatusCard(context, sync),
                  ),
                  const SizedBox(height: 18),
                  _buildTaskListCard(context, isWide),
                ] else if (_subTab == 2)
                  _buildGroupRulesSection(context, isWide)
                else if (_loading && !_hasLoadedOnce)
                  const NeuSkeletonCard(rows: 3)
                else if (_loadFailed)
                  NeuEmptyState(
                      icon: Icons.cloud_off_outlined,
                      title: '无法读取备份目录',
                      subtitle: '请检查本机服务后重试。',
                      action:
                          NeuButton(label: '重新加载', onPressed: _loadData))
                else
                  _buildStorageConfigCard(context, isWide),
              ],
            ),
          ),
        ),
      ])),
    );
  }

  Widget _buildGroupRulesSection(BuildContext context, bool isWide) {
    final textTheme = Theme.of(context).textTheme;
    final activeMirrorCount = _mirrorRoots.where((r) => r.isActive).length;

    return Semantics(
      container: true,
      label: '设备组备份与镜像同步规则',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Wrap(
              spacing: NeuSpace.sm,
              runSpacing: NeuSpace.sm,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Text(
                          '同步规则  ${_groupRules.length}',
                          style: textTheme.titleMedium,
                        ),
                        NeuStatusBadge(
                          label: '镜像目录 $activeMirrorCount',
                          tone: NeuStatusTone.neutral,
                          showDot: false,
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '镜像启用前需预览变更',
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
                Wrap(
                  spacing: NeuSpace.sm,
                  runSpacing: NeuSpace.xs,
                  children: <Widget>[
                    NeuButton(
                      label: '登记本机镜像目录',
                      icon: Icons.folder_special_outlined,
                      semanticLabel: '登记本机镜像目录',
                      onPressed: _openRegisterMirrorRootDialog,
                    ),
                    NeuButton(
                      label: '新建组规则',
                      icon: Icons.add_circle_outline_rounded,
                      tone: NeuButtonTone.primary,
                      semanticLabel: '新建设备组备份或镜像同步规则',
                      onPressed: () => _openGroupRuleDialog(),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),
            const WorkspaceStatusBanner(
              tone: NeuStatusTone.neutral,
              message: '镜像模式支持普通文件、空目录与兼容修改时间，不支持符号链接和特殊文件；启用前须确认变更预览。',
            ),
            const SizedBox(height: 14),
            if (_loading && !_hasLoadedOnce && _groupRules.isEmpty)
              const NeuSkeletonCard(rows: 2, compact: true)
            else if (_loadFailed && _groupRules.isEmpty)
              NeuEmptyState(
                icon: Icons.cloud_off_rounded,
                title: '设备组规则加载失败',
                subtitle: '请检查本地服务状态后重试。',
                action: NeuButton(
                  label: '重新加载',
                  icon: Icons.refresh_rounded,
                  onPressed: _loadData,
                ),
              )
            else if (_groupRules.isEmpty)
              const NeuEmptyState(
                icon: Icons.hub_outlined,
                title: '暂无设备组同步规则',
                subtitle: '选择设备组、源文件夹和目标成员，即可开始同步。',
              )
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  for (var i = 0; i < _groupRules.length; i++) ...<Widget>[
                    _buildGroupRuleItem(context, _groupRules[i]),
                    if (i < _groupRules.length - 1) const SizedBox(height: 12),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildGroupRuleItem(BuildContext context, GroupRuleViewModel view) {
    final textTheme = Theme.of(context).textTheme;
    final neu = NeuTheme.of(context);
    final rule = view.rule;
    final isSyncing = _syncingGroupRuleIds.contains(rule.ruleId);
    final isToggling = _togglingGroupRuleIds.contains(rule.ruleId);
    final isPreviewing = _previewingGroupRuleIds.contains(rule.ruleId);

    final srcName = _resolveDeviceName(rule.sourceDeviceId);
    final targetNames = view.bindings.isEmpty
        ? '未绑定目标'
        : view.bindings
            .map((b) => _resolveDeviceName(b.targetDeviceId))
            .join(', ');

    return Semantics(
      container: true,
      label: '组规则 ${rule.name}，${rule.modeLabel}，$srcName 到 $targetNames',
      child: NeuCard(
        key: ValueKey<String>('group_rule_${rule.ruleId}'),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                NeuIconBadge(
                  icon: rule.isMirrorSync
                      ? Icons.compare_arrows_rounded
                      : Icons.backup_rounded,
                  color: rule.isMirrorSync ? neu.warning : neu.accent,
                  backgroundColor:
                      rule.isMirrorSync ? neu.folderGoldSoft : neu.accentSoft,
                  size: 40,
                  iconSize: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: <Widget>[
                          Text(rule.name, style: textTheme.titleSmall),
                          NeuStatusBadge(
                            label: rule.modeLabel,
                            tone: rule.isMirrorSync
                                ? NeuStatusTone.warning
                                : NeuStatusTone.accent,
                            showDot: false,
                          ),
                          if (rule.isMirrorSync)
                            NeuStatusBadge(
                              label: '归档保留 ${rule.archiveRetentionDays} 天',
                              tone: NeuStatusTone.neutral,
                              showDot: false,
                            ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '$srcName  →  $targetNames',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '源目录：${rule.sourceRoot}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                NeuSwitch(
                  title: '',
                  semanticLabel: '切换组规则 ${rule.name} 启用状态',
                  value: rule.enabled,
                  onChanged:
                      isToggling ? null : (val) => _toggleGroupRule(view, val),
                ),
              ],
            ),
            if (view.bindings.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: <Widget>[
                  for (final binding in view.bindings)
                    Builder(
                      builder: (context) {
                        final (label, tone) = _bindingStatusMeta(binding);
                        final tName =
                            _resolveDeviceName(binding.targetDeviceId);
                        return NeuStatusBadge(
                          label: '$tName · $label',
                          tone: tone,
                        );
                      },
                    ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: NeuSpace.xs,
              runSpacing: NeuSpace.xs,
              children: <Widget>[
                NeuButton(
                  label: '变更预览',
                  icon: Icons.preview_rounded,
                  loading: isPreviewing,
                  semanticLabel: '预览组规则 ${rule.name} 变更',
                  onPressed: () => _showMirrorPreviewDialog(
                    rule,
                    requireConfirmToEnable: false,
                  ),
                ),
                NeuButton(
                  label: '立即同步',
                  icon: Icons.sync_rounded,
                  loading: isSyncing,
                  semanticLabel: '立即执行组规则 ${rule.name} 同步',
                  onPressed:
                      rule.enabled ? () => _triggerGroupRuleSync(view) : null,
                ),
                NeuButton(
                  label: '编辑',
                  icon: Icons.edit_outlined,
                  semanticLabel: '编辑组规则 ${rule.name}',
                  onPressed: () => _openGroupRuleDialog(editing: view),
                ),
                NeuButton(
                  label: '删除',
                  icon: Icons.delete_outline_rounded,
                  tone: NeuButtonTone.danger,
                  semanticLabel: '删除组规则 ${rule.name}',
                  onPressed: () => _deleteGroupRule(view),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // 全局备份策略与聚合状态卡：
  // 清晰区分“全局自动备份暂停”（影响所有监听/重连/心跳）与单条规则的启停；
  // 进度条明确说明为全部任务的聚合同步进度，避免误判为某单一目录进度。
  Widget _buildBackupStatusCard(BuildContext context, SyncProgressEvent? sync) {
    final textTheme = Theme.of(context).textTheme;
    final neu = NeuTheme.of(context);
    final isActive = sync != null &&
        (sync.status.toLowerCase().startsWith('sync') ||
            sync.status.toLowerCase().startsWith('upload') ||
            sync.status.toLowerCase() == 'scanning');

    final String processedStr;
    if (sync == null) {
      processedStr =
          _folders.isEmpty ? '添加文件夹后，仅增量上传变化的数据块。' : '当前空闲，等待下一次变更或定时扫描';
    } else if (sync.totalBytes <= 0) {
      processedStr =
          '聚合已处理 ${SystemEnvHelper.formatBytes(sync.bytesProcessed)}';
    } else {
      processedStr =
          '聚合进度 ${SystemEnvHelper.formatBytes(sync.bytesProcessed)} / ${SystemEnvHelper.formatBytes(sync.totalBytes)}';
    }
    final ratio = sync?.progressRatio ?? 0.0;
    final speedLabel = (sync != null && sync.throughputBps > 0)
        ? '${SystemEnvHelper.formatBytes(sync.throughputBps)}/s'
        : (isActive ? '测速中…' : null);

    return NeuCard(
      backgroundColor: Color.lerp(
        neu.surface,
        _syncPaused ? neu.warning : neu.accent,
        neu.isDark ? .12 : .055,
      ),
      borderColor: _syncPaused
          ? neu.warning.withValues(alpha: 0.36)
          : neu.hairlineBorder,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Text(
                          _syncPaused ? '自动备份已全局暂停' : _syncTitle(sync),
                          style: textTheme.titleMedium,
                        ),
                        NeuStatusBadge(
                          label: _syncPaused
                              ? '全局暂停'
                              : (isActive ? '同步中' : '自动监听中'),
                          tone: _syncPaused
                              ? NeuStatusTone.warning
                              : (isActive
                                  ? NeuStatusTone.accent
                                  : NeuStatusTone.healthy),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _syncPaused
                          ? '全局暂停会停止所有目录的文件监听、定时扫描与重连心跳，不会删除规则。'
                          : (sync != null && sync.totalChunks > 0
                              ? '聚合去重率 ${(sync.dedupRatio * 100).round()}% · 已跳过 ${sync.chunksDeduplicated} 块'
                              : '增量去重引擎 · 仅传输变更数据块'),
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (speedLabel != null &&
                  MediaQuery.sizeOf(context).width >= 500) ...<Widget>[
                NeuStatusBadge(
                  label: speedLabel,
                  tone: NeuStatusTone.accent,
                ),
                const SizedBox(width: 8),
              ],
              NeuButton(
                size: ControlSize.small,
                tone:
                    _syncPaused ? NeuButtonTone.primary : NeuButtonTone.neutral,
                loading: _togglingGlobalPause,
                label: _syncPaused ? '恢复自动备份' : '暂停自动备份',
                onPressed: _togglingGlobalPause ? null : _toggleGlobalPause,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Flexible(
                child: Text(
                  processedStr,
                  style: textTheme.labelMedium?.copyWith(
                    color: neu.textPrimary,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ),
              if (sync != null && sync.filePath.isNotEmpty)
                Flexible(
                  child: Text(
                    SystemEnvHelper.folderDisplayName(sync.filePath),
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall,
                  ),
                ),
            ],
          ),
          if (sync != null && sync.totalBytes > 0) ...<Widget>[
            const SizedBox(height: 10),
            NeuProgressBar(
              active: isActive,
              value: ratio,
              height: 5,
              semanticLabel: '全部备份任务聚合进度',
            ),
          ],
        ],
      ),
    );
  }

  // 本机备份任务列表：
  // 1. 将旧版静态“实时 · 增量”徽章替换为带下拉箭头的 WorkspaceActionTrigger，就地选择实时/每日/手动；
  // 2. 宽屏保留独立“扫描”动作，取消更多菜单中的重复入口，并把“删除备份任务”以分隔线归入危险组；
  // 3. 点击行主体可打开单条规则详情检查器，完整查看/复制路径并理解规则与全局暂停关系。
  Widget _buildTaskListCard(BuildContext context, bool isWide) {
    final neu = NeuTheme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: WorkspaceSectionHeader(
                title: '源文件夹',
                count: _folders.length,
              ),
            ),
            NeuButton(
              size: ControlSize.small,
              label: '刷新',
              icon: Icons.refresh_rounded,
              loading: _loading && _hasLoadedOnce,
              onPressed: _loadData,
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_loading && !_hasLoadedOnce)
          const NeuSkeletonCard(rows: 2, compact: true)
        else if (_loadFailed && _folders.isEmpty)
          NeuEmptyState(
            icon: Icons.cloud_off_rounded,
            title: '备份任务加载失败',
            subtitle: '请检查本地服务状态后重试。',
            action: NeuButton(
              label: '重新加载',
              icon: Icons.refresh_rounded,
              onPressed: _loadData,
            ),
          )
        else if (_folders.isEmpty)
          NeuEmptyState(
            icon: Icons.folder_copy_outlined,
            title: '尚未添加备份目录',
            subtitle: '新建任务后，可在这里直接调整实时/每日/手动计划和启用状态。',
            action: NeuButton(
              label: '新建备份任务',
              icon: Icons.add_rounded,
              tone: NeuButtonTone.primary,
              onPressed: _openCreateTaskDialog,
            ),
          )
        else
          NeuCard(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Column(
              children: <Widget>[
                for (var i = 0; i < _folders.length; i++)
                  Builder(
                    key: ValueKey<String>(_folders[i].ruleId),
                    builder: (context) {
                      final folder = _folders[i];
                      final isScanning =
                          _scanningRuleIds.contains(folder.ruleId);
                      final isToggling =
                          _togglingRuleIds.contains(folder.ruleId);
                      final isScheduling =
                          _schedulingRuleIds.contains(folder.ruleId);
                      final displayName = SystemEnvHelper.folderDisplayName(
                        folder.localDir,
                      );

                      return WorkspaceObjectRow(
                        title: displayName,
                        subtitle: isWide
                            ? folder.localDir
                            : '${folder.scheduleLabel} · ${folder.localDir}',
                        subtitleTooltip: folder.localDir,
                        selected: _selectedRuleId == folder.ruleId,
                        leading: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: neu.insetSurface,
                            borderRadius:
                                const BorderRadius.all(Radius.circular(8)),
                          ),
                          child: Center(
                            child: AppSvgIcon(
                              AppIconGlyph.folder,
                              size: 17,
                              color: folder.enabled
                                  ? neu.textPrimary
                                  : neu.slateMuted,
                            ),
                          ),
                        ),
                        trailingActions: <Widget>[
                          if (isWide)
                            WorkspaceActionTrigger<String>(
                              value: folder.scheduleMode,
                              label: folder.scheduleLabel,
                              loading: isScheduling,
                              tooltip: '调整 $displayName 的备份计划',
                              semanticLabel:
                                  '$displayName 当前计划 ${folder.scheduleLabel}，点击切换',
                              choices: _scheduleChoices,
                              onSelected: (mode) =>
                                  _changeRuleSchedule(folder, mode),
                            ),
                          NeuSwitch(
                            title: '',
                            semanticLabel: '切换 $displayName 自动备份',
                            value: folder.enabled,
                            onChanged: isToggling
                                ? null
                                : (val) => _toggleRule(folder, val),
                          ),
                          if (isWide)
                            NeuButton(
                              size: ControlSize.small,
                              label: '扫描',
                              icon: Icons.play_arrow_rounded,
                              loading: isScanning,
                              semanticLabel: '立即扫描 $displayName',
                              onPressed: isScanning
                                  ? null
                                  : () => _triggerRuleScan(folder),
                            ),
                          PopupMenuButton<String>(
                            tooltip: '$displayName 更多操作',
                            icon: isScanning && !isWide
                                ? const SizedBox(
                                    width: 17,
                                    height: 17,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : AppSvgIcon(
                                    AppIconGlyph.more,
                                    size: 16,
                                    color: neu.textSecondary,
                                  ),
                            onSelected: (value) async {
                              if (value == 'inspect') {
                                unawaited(_inspectRule(folder));
                              } else if (value == 'copy_path') {
                                await Clipboard.setData(
                                  ClipboardData(text: folder.localDir),
                                );
                                if (context.mounted) {
                                  NeuToast.success(context, '已复制路径');
                                }
                              } else if (value == 'scan') {
                                unawaited(_triggerRuleScan(folder));
                              } else if (value == 'sched_realtime') {
                                unawaited(
                                    _changeRuleSchedule(folder, 'realtime'));
                              } else if (value == 'sched_daily') {
                                unawaited(_changeRuleSchedule(folder, 'daily'));
                              } else if (value == 'sched_manual') {
                                unawaited(
                                    _changeRuleSchedule(folder, 'manual'));
                              } else if (value == 'delete') {
                                unawaited(_removeFolder(folder));
                              }
                            },
                            itemBuilder: (context) => <PopupMenuEntry<String>>[
                              const PopupMenuItem<String>(
                                value: 'inspect',
                                child: Text('查看规则详情'),
                              ),
                              const PopupMenuItem<String>(
                                value: 'copy_path',
                                child: Text('复制文件夹路径'),
                              ),
                              if (!isWide) ...<PopupMenuEntry<String>>[
                                const PopupMenuDivider(),
                                const PopupMenuItem<String>(
                                  value: 'scan',
                                  child: Text('立即增量扫描'),
                                ),
                                const PopupMenuItem<String>(
                                  value: 'sched_realtime',
                                  child: Text('计划设为：实时 · 增量'),
                                ),
                                const PopupMenuItem<String>(
                                  value: 'sched_daily',
                                  child: Text('计划设为：每日 · 增量'),
                                ),
                                const PopupMenuItem<String>(
                                  value: 'sched_manual',
                                  child: Text('计划设为：手动'),
                                ),
                              ],
                              const PopupMenuDivider(),
                              PopupMenuItem<String>(
                                value: 'delete',
                                child: Row(
                                  children: <Widget>[
                                    Icon(
                                      Icons.delete_outline_rounded,
                                      size: 17,
                                      color: neu.danger,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '删除备份任务',
                                      style: TextStyle(color: neu.danger),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                        showDivider: i < _folders.length - 1,
                        onTap: () => _inspectRule(folder),
                      );
                    },
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildStorageConfigCard(BuildContext context, bool isWide,
      {bool inDrawer = false}) {
    final textTheme = Theme.of(context).textTheme;
    final neu = NeuTheme.of(context);

    return AnimatedBuilder(
      animation: _targetControllersListenable,
      builder: (context, _) {
        final primaryDrive =
            SystemEnvHelper.extractDriveKey(_primaryDirController.text);
        final fallbackDrive =
            SystemEnvHelper.extractDriveKey(_fallbackDirController.text);
        final sameDriveConflict = primaryDrive != null &&
            fallbackDrive != null &&
            primaryDrive == fallbackDrive;

        final content = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (!inDrawer) ...[
              Row(children: [
                Icon(Icons.folder_open_rounded, size: 20, color: neu.accent),
                const SizedBox(width: 10),
                Text('备份存储位置', style: textTheme.titleMedium),
              ]),
              const Divider(height: 28)
            ],
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              decoration: BoxDecoration(
                color: neu.insetSurface,
                borderRadius: const BorderRadius.all(Radius.circular(10)),
                border: Border.all(color: neu.hairlineBorder),
              ),
              child: Text(
                _primaryRoot.isEmpty
                    ? '备份文件保存在所选位置的 everyonenasbackup 子目录，与已有文件分开。'
                    : '隔离目录（实际写入位置）：\n$_primaryRoot'
                        '${_fallbackRoot == null ? '' : '\n备用隔离目录：$_fallbackRoot'}',
                style: textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: 14),
            if (isWide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Expanded(
                    child: NeuInsetField(
                      controller: _primaryDirController,
                      label: primaryDrive == null
                          ? '主备份文件夹'
                          : '主备份文件夹（$primaryDrive）',
                      hint: Platform.isAndroid
                          ? '/storage/emulated/0/EveryoneNAS'
                          : r'D:\EveryoneNAS_Primary',
                      prefixIcon: Icons.save_outlined,
                    ),
                  ),
                  const SizedBox(width: NeuSpace.sm),
                  NeuButton(
                    label: '浏览',
                    icon: Icons.folder_open_outlined,
                    onPressed: () => _pickTargetDirectory(isPrimary: true),
                  ),
                ],
              )
            else ...<Widget>[
              NeuInsetField(
                controller: _primaryDirController,
                label:
                    primaryDrive == null ? '主备份文件夹' : '主备份文件夹（$primaryDrive）',
                hint: Platform.isAndroid
                    ? '/storage/emulated/0/EveryoneNAS'
                    : r'D:\EveryoneNAS_Primary',
                prefixIcon: Icons.save_outlined,
              ),
              const SizedBox(height: NeuSpace.sm),
              NeuButton(
                label: '浏览主目录',
                icon: Icons.folder_open_outlined,
                expanded: true,
                onPressed: () => _pickTargetDirectory(isPrimary: true),
              ),
            ],
            const SizedBox(height: 12),
            if (isWide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Expanded(
                    child: NeuInsetField(
                      controller: _fallbackDirController,
                      label: fallbackDrive == null
                          ? '备用备份文件夹（可选，需不同存储卷）'
                          : '备用备份文件夹（$fallbackDrive）',
                      hint: Platform.isAndroid
                          ? '/storage/<SD_UUID>/EveryoneNAS_Backup'
                          : r'E:\EveryoneNAS_Backup',
                      errorText: sameDriveConflict
                          ? '备用存储位置不能与主备份位于同一存储卷（当前同为 $primaryDrive）'
                          : null,
                      prefixIcon: Icons.drive_file_move_outlined,
                    ),
                  ),
                  const SizedBox(width: NeuSpace.sm),
                  NeuButton(
                    label: '浏览',
                    icon: Icons.folder_open_outlined,
                    onPressed: () => _pickTargetDirectory(isPrimary: false),
                  ),
                ],
              )
            else ...<Widget>[
              NeuInsetField(
                controller: _fallbackDirController,
                label: fallbackDrive == null
                    ? '备用备份文件夹（可选，需不同存储卷）'
                    : '备用备份文件夹（$fallbackDrive）',
                hint: Platform.isAndroid
                    ? '/storage/<SD_UUID>/EveryoneNAS_Backup'
                    : r'E:\EveryoneNAS_Backup',
                errorText: sameDriveConflict
                    ? '备用存储位置不能与主备份位于同一存储卷（当前同为 $primaryDrive）'
                    : null,
                prefixIcon: Icons.drive_file_move_outlined,
              ),
              const SizedBox(height: NeuSpace.sm),
              NeuButton(
                label: '浏览备用目录',
                icon: Icons.folder_open_outlined,
                expanded: true,
                onPressed: () => _pickTargetDirectory(isPrimary: false),
              ),
            ],
            const SizedBox(height: 14),
            NeuButton(
              label: '保存目录',
              icon: Icons.check_rounded,
              tone: NeuButtonTone.primary,
              loading: _savingTargets,
              onPressed:
                  sameDriveConflict || _primaryDirController.text.trim().isEmpty
                      ? null
                      : _saveBackupTargets,
            ),
          ],
        );
        return inDrawer
            ? content
            : NeuCard(padding: const EdgeInsets.all(18), child: content);
      },
    );
  }
}

class _GroupRuleEditorDialog extends StatefulWidget {
  const _GroupRuleEditorDialog({
    required this.bridge,
    required this.deviceGroups,
    required this.mirrorRoots,
    required this.pairedPeers,
    this.editing,
  });

  final LanVaultBridge bridge;
  final List<DeviceGroupViewModel> deviceGroups;
  final List<MirrorRootModel> mirrorRoots;
  final List<PairedPeerModel> pairedPeers;
  final GroupRuleViewModel? editing;

  @override
  State<_GroupRuleEditorDialog> createState() => _GroupRuleEditorDialogState();
}

class _GroupRuleEditorDialogState extends State<_GroupRuleEditorDialog> {
  late String _selectedGroupId;
  late String _mode;
  late final TextEditingController _nameController;
  late final TextEditingController _sourceRootController;
  late final TextEditingController _retentionDaysController;

  final Set<String> _selectedTargets = <String>{};
  final Map<String, String?> _selectedMirrorRootByTarget = <String, String?>{};
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    final edit = widget.editing;
    _selectedGroupId =
        edit?.rule.groupId ?? widget.deviceGroups.first.group.groupId;
    _mode = edit?.rule.mode ?? 'diff_backup';
    _nameController = TextEditingController(text: edit?.rule.name ?? '');
    _sourceRootController =
        TextEditingController(text: edit?.rule.sourceRoot ?? '');
    _retentionDaysController = TextEditingController(
      text: (edit?.rule.archiveRetentionDays ?? 30).toString(),
    );
    if (edit != null) {
      for (final b in edit.bindings) {
        if (b.enabled && !b.isRevoked) {
          _selectedTargets.add(b.targetDeviceId);
          _selectedMirrorRootByTarget[b.targetDeviceId] = b.mirrorRootId;
        }
      }
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _sourceRootController.dispose();
    _retentionDaysController.dispose();
    super.dispose();
  }

  DeviceGroupViewModel get _currentGroup {
    return widget.deviceGroups.firstWhere(
      (g) => g.group.groupId == _selectedGroupId,
      orElse: () => widget.deviceGroups.first,
    );
  }

  String _deviceLabel(String deviceId) {
    for (final p in widget.pairedPeers) {
      if (p.deviceId == deviceId) {
        return p.deviceName.trim().isEmpty ? p.deviceId : p.deviceName.trim();
      }
    }
    return deviceId;
  }

  Future<void> _browseSource() async {
    final picked = await widget.bridge.pickDirectory(
      description: '选择组同步规则的本地源目录',
    );
    if (picked != null && mounted) {
      setState(() {
        _sourceRootController.text = picked;
        if (_nameController.text.trim().isEmpty) {
          _nameController.text = SystemEnvHelper.folderDisplayName(picked);
        }
      });
    }
  }

  Future<void> _submit() async {
    final sourceRoot = _sourceRootController.text.trim();
    if (sourceRoot.isEmpty) {
      NeuToast.warning(context, '请先选择或输入源目录路径');
      return;
    }
    if (_selectedTargets.isEmpty) {
      NeuToast.warning(context, '请至少选择一个目标设备成员');
      return;
    }
    final retentionDays =
        int.tryParse(_retentionDaysController.text.trim()) ?? 30;
    if (retentionDays <= 0) {
      NeuToast.warning(context, '镜像归档保留天数必须大于 0');
      return;
    }

    final isMirror = _mode == 'mirror_sync';
    if (isMirror) {
      for (final targetId in _selectedTargets) {
        final mroot = _selectedMirrorRootByTarget[targetId];
        if (mroot == null || mroot.isEmpty) {
          NeuToast.warning(
            context,
            '镜像模式下必须为目标「${_deviceLabel(targetId)}」选择已登记的镜像目录',
          );
          return;
        }
      }
    }

    setState(() => _submitting = true);
    try {
      final edit = widget.editing;
      final requiresPreview = isMirror &&
          (edit == null ||
              !edit.rule.isMirrorSync ||
              edit.rule.sourceRoot != sourceRoot);

      // 若为镜像模式且需要预览确认，先以停用状态落盘并建立绑定，预览确认后再启用。
      final savedRule = await widget.bridge.upsertGroupRule(
        ruleId: edit?.rule.ruleId,
        groupId: _selectedGroupId,
        name: _nameController.text.trim().isEmpty
            ? SystemEnvHelper.folderDisplayName(sourceRoot)
            : _nameController.text.trim(),
        mode: _mode,
        sourceRoot: sourceRoot,
        archiveRetentionDays: retentionDays,
        enabled: requiresPreview ? false : (edit?.rule.enabled ?? true),
      );

      final existingByTarget = <String, RuleTargetBindingModel>{
        if (edit != null)
          for (final b in edit.bindings) b.targetDeviceId: b,
      };

      for (final targetId in _selectedTargets) {
        final existingBinding = existingByTarget[targetId];
        await widget.bridge.upsertRuleTargetBinding(
          bindingId: existingBinding?.bindingId,
          ruleId: savedRule.ruleId,
          targetDeviceId: targetId,
          targetVaultId: isMirror ? null : 'default',
          mirrorRootId: isMirror ? _selectedMirrorRootByTarget[targetId] : null,
          enabled: true,
        );
      }

      if (edit != null) {
        for (final prev in edit.bindings) {
          if (!_selectedTargets.contains(prev.targetDeviceId) && prev.enabled) {
            await widget.bridge.disableRuleTargetBinding(prev.bindingId);
          }
        }
      }

      if (requiresPreview) {
        final previews = await widget.bridge.previewGroupRule(savedRule.ruleId);
        if (!mounted) return;
        final confirmed = await showNeuDialog<bool>(
          context: context,
          builder: (previewContext) => _MirrorPreviewDialog(
            ruleName: savedRule.name,
            isMirrorMode: true,
            previews: previews,
            pairedPeers: widget.pairedPeers,
            requireConfirmToEnable: true,
          ),
        );
        if (confirmed == true) {
          await widget.bridge.toggleGroupRule(
            ruleId: savedRule.ruleId,
            enabled: true,
          );
          if (!mounted) return;
          NeuToast.success(context, '已确认变更预览并启用镜像规则「${savedRule.name}」');
        } else {
          if (!mounted) return;
          NeuToast.info(
            context,
            '规则「${savedRule.name}」已保存为停用状态，预览确认后可随时启用',
          );
        }
      } else {
        if (!mounted) return;
        NeuToast.success(context, '组规则「${savedRule.name}」已保存');
      }

      Navigator.of(context).pop(true);
    } catch (err) {
      if (!mounted) return;
      setState(() => _submitting = false);
      NeuToast.error(
        context,
        '保存组规则失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final members = _currentGroup.activeMembers;
    final activeRoots =
        widget.mirrorRoots.where((r) => r.isActive).toList(growable: false);

    return NeuDialog(
      title: widget.editing == null ? '新建设备组规则' : '编辑设备组规则',
      showCloseButton: !_submitting,
      subtitle: _mode == 'mirror_sync'
          ? '目标目录将跟随源目录变化，启用前请核对预览。'
          : '仅备份发生变化的文件，保留可恢复的历史版本。',
      maxWidth: 540,
      actions: <Widget>[
        NeuButton(
          label: '取消',
          semanticLabel: '取消编辑组规则',
          onPressed:
              _submitting ? null : () => Navigator.of(context).pop(false),
        ),
        NeuButton(
          label: _mode == 'mirror_sync' ? '保存并预览变更' : '保存规则',
          icon: _mode == 'mirror_sync'
              ? Icons.preview_rounded
              : Icons.check_rounded,
          tone: NeuButtonTone.primary,
          loading: _submitting,
          semanticLabel: '保存设备组规则',
          onPressed: _submit,
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          NeuSegmentedControl<String>(
            semanticLabel: '选择同步模式',
            value: _mode,
            onChanged: (val) => setState(() => _mode = val),
            segments: const <NeuSegment<String>>[
              NeuSegment<String>(
                value: 'diff_backup',
                label: '差异备份',
              ),
              NeuSegment<String>(
                value: 'mirror_sync',
                label: '镜像同步',
              ),
            ],
          ),
          const SizedBox(height: 14),
          NeuDropdown<String>(
            label: '所属设备组',
            prefixIcon: Icons.workspaces_outlined,
            value: _selectedGroupId,
            options: widget.deviceGroups
                .map(
                  (g) => NeuDropdownOption<String>(
                    value: g.group.groupId,
                    label: g.group.name,
                    subtitle: '${g.activeMembers.length} 台设备',
                  ),
                )
                .toList(growable: false),
            onChanged: (val) {
              if (val != null) {
                setState(() {
                  _selectedGroupId = val;
                  _selectedTargets.clear();
                });
              }
            },
          ),
          const SizedBox(height: 12),
          NeuInsetField(
            controller: _nameController,
            label: '规则名称',
            hint: '例如：工作文档多机备份',
            prefixIcon: Icons.drive_file_rename_outline_rounded,
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                child: NeuInsetField(
                  controller: _sourceRootController,
                  label: '源目录路径',
                  hint: Platform.isAndroid
                      ? '/storage/emulated/0/Documents'
                      : r'C:\Users\Documents',
                  prefixIcon: Icons.folder_outlined,
                ),
              ),
              const SizedBox(width: NeuSpace.sm),
              NeuButton(
                label: '浏览',
                icon: Icons.folder_open_rounded,
                semanticLabel: '浏览选择源目录',
                onPressed: _browseSource,
              ),
            ],
          ),
          if (_mode == 'mirror_sync') ...<Widget>[
            const SizedBox(height: 12),
            NeuInsetField(
              controller: _retentionDaysController,
              label: '镜像历史归档保留天数（默认 30 天）',
              hint: '30',
              keyboardType: TextInputType.number,
              prefixIcon: Icons.history_toggle_off_rounded,
            ),
            const SizedBox(height: 8),
            Text(
              '镜像同步仅处理常规文件、空目录与可表示 mtime；不支持符号链接与特殊文件。',
              style: textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 14),
          const Divider(height: 18),
          Text('目标成员  ${_selectedTargets.length} / ${members.length}',
              style: textTheme.titleSmall),
          const SizedBox(height: 8),
          if (members.isEmpty)
            Text('该设备组暂无活跃成员', style: textTheme.bodySmall)
          else
            Column(
              children: <Widget>[
                for (final member in members) ...<Widget>[
                  Builder(
                    builder: (context) {
                      final isSelected =
                          _selectedTargets.contains(member.deviceId);
                      final deviceRoots = activeRoots
                          .where((r) => r.deviceId == member.deviceId)
                          .toList(growable: false);
                      final selectableRoots =
                          deviceRoots.isNotEmpty ? deviceRoots : activeRoots;
                      return NeuCard(
                        inset: true,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            NeuSwitch(
                              title: _deviceLabel(member.deviceId),
                              subtitle: member.isCoordinator
                                  ? '本机 / 协调者'
                                  : '成员设备 (${member.deviceId})',
                              semanticLabel:
                                  '选择目标设备 ${_deviceLabel(member.deviceId)}',
                              value: isSelected,
                              onChanged: (checked) {
                                setState(() {
                                  if (checked) {
                                    _selectedTargets.add(member.deviceId);
                                    if (_mode == 'mirror_sync' &&
                                        _selectedMirrorRootByTarget[
                                                member.deviceId] ==
                                            null &&
                                        selectableRoots.isNotEmpty) {
                                      _selectedMirrorRootByTarget[
                                              member.deviceId] =
                                          selectableRoots.first.mirrorRootId;
                                    }
                                  } else {
                                    _selectedTargets.remove(member.deviceId);
                                  }
                                });
                              },
                            ),
                            if (isSelected &&
                                _mode == 'mirror_sync') ...<Widget>[
                              const SizedBox(height: 8),
                              NeuDropdown<String>(
                                label: '目标镜像根目录',
                                emptyHint: '请先点击“登记本机镜像目录”',
                                prefixIcon: Icons.folder_special_outlined,
                                value: _selectedMirrorRootByTarget[
                                    member.deviceId],
                                options: selectableRoots
                                    .map(
                                      (r) => NeuDropdownOption<String>(
                                        value: r.mirrorRootId,
                                        label: r.label,
                                        subtitle: r.canonicalRoot,
                                      ),
                                    )
                                    .toList(growable: false),
                                onChanged: (rootId) {
                                  setState(() {
                                    _selectedMirrorRootByTarget[
                                        member.deviceId] = rootId;
                                  });
                                },
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

class _MirrorPreviewDialog extends StatelessWidget {
  const _MirrorPreviewDialog({
    required this.ruleName,
    required this.isMirrorMode,
    required this.previews,
    required this.pairedPeers,
    required this.requireConfirmToEnable,
  });

  final String ruleName;
  final bool isMirrorMode;
  final List<MirrorPreviewModel> previews;
  final List<PairedPeerModel> pairedPeers;
  final bool requireConfirmToEnable;

  String _peerLabel(String deviceId) {
    for (final p in pairedPeers) {
      if (p.deviceId == deviceId) {
        return p.deviceName.trim().isEmpty ? p.deviceId : p.deviceName.trim();
      }
    }
    return deviceId;
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final neu = NeuTheme.of(context);
    return NeuDialog(
      title: '变更预览 · $ruleName',
      subtitle: isMirrorMode
          ? '镜像会覆盖或移除目标文件。旧版本会先归档，请逐项核对。'
          : '核对差异备份本次扫描的新增、更新与变更统计。',
      maxWidth: 520,
      actions: <Widget>[
        NeuButton(
          label: requireConfirmToEnable ? '暂不启用' : '关闭',
          semanticLabel: requireConfirmToEnable ? '暂不启用镜像规则' : '关闭变更预览',
          onPressed: () => Navigator.of(context).pop(false),
        ),
        if (requireConfirmToEnable)
          NeuButton(
            label: '确认预览并启用规则',
            icon: Icons.check_circle_outline_rounded,
            tone: NeuButtonTone.primary,
            semanticLabel: '确认变更预览并启用镜像规则',
            onPressed: () => Navigator.of(context).pop(true),
          ),
      ],
      child: previews.isEmpty
          ? NeuCard(
              inset: true,
              padding: const EdgeInsets.all(14),
              child: Text(
                '当前规则尚未包含可预览的活跃目标绑定。',
                style: textTheme.bodySmall,
              ),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Wrap(spacing: 12, runSpacing: 8, children: [
                  Text('${previews.length} 台目标设备', style: textTheme.titleSmall),
                  Text(
                      '覆盖 ${previews.fold<int>(0, (n, p) => n + p.overwriteCount)} 项',
                      style: textTheme.bodyMedium),
                  Text(
                      '移除 ${previews.fold<int>(0, (n, p) => n + p.removeCount)} 项',
                      style:
                          textTheme.bodyMedium?.copyWith(color: neu.warning)),
                ]),
                const Divider(height: 24),
                for (final report in previews) ...<Widget>[
                  NeuCard(
                    inset: true,
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '目标设备：${_peerLabel(report.targetDeviceId)}',
                          style: textTheme.titleSmall,
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: <Widget>[
                            NeuStatusBadge(
                              label: '新增 ${report.addCount}',
                              tone: NeuStatusTone.healthy,
                              showDot: false,
                            ),
                            NeuStatusBadge(
                              label: '覆盖 ${report.overwriteCount}',
                              tone: NeuStatusTone.accent,
                              showDot: false,
                            ),
                            NeuStatusBadge(
                              label: '移除 ${report.removeCount}',
                              tone: report.removeCount > 0
                                  ? NeuStatusTone.warning
                                  : NeuStatusTone.neutral,
                              showDot: false,
                            ),
                            NeuStatusBadge(
                              label: '阻塞 ${report.blockedCount}',
                              tone: report.blockedCount > 0
                                  ? NeuStatusTone.danger
                                  : NeuStatusTone.neutral,
                              showDot: false,
                            ),
                            NeuStatusBadge(
                              label: '未变化 ${report.unchangedCount}',
                              tone: NeuStatusTone.neutral,
                              showDot: false,
                            ),
                          ],
                        ),
                        if (report.conflicts.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 10),
                          Text(
                            '冲突与阻塞明细 (${report.conflicts.length})',
                            style: textTheme.labelMedium?.copyWith(
                              color: neu.danger,
                            ),
                          ),
                          const SizedBox(height: 4),
                          for (final conflict in report.conflicts)
                            Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Text(
                                '• $conflict',
                                style: textTheme.bodySmall?.copyWith(
                                  color: neu.danger,
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
              ],
            ),
    );
  }
}

class _CreateBackupTaskDialog extends StatefulWidget {
  const _CreateBackupTaskDialog({
    required this.bridge,
    required this.existingRules,
  });

  final LanVaultBridge bridge;
  final List<SyncRuleModel> existingRules;

  @override
  State<_CreateBackupTaskDialog> createState() =>
      _CreateBackupTaskDialogState();
}

class _CreateBackupTaskDialogState extends State<_CreateBackupTaskDialog> {
  final TextEditingController _dirController = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _dirController.dispose();
    super.dispose();
  }

  Future<void> _browse() async {
    try {
      final picked = await widget.bridge.pickDirectory(
        description: '选择需要自动备份的本地文件夹',
      );
      if (picked != null && mounted) {
        setState(() => _dirController.text = picked);
      }
    } catch (err) {
      if (!mounted) return;
      NeuToast.error(
        context,
        '打开文件夹选择器失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final dirPath = _dirController.text.trim();
    if (dirPath.isEmpty) {
      NeuToast.warning(context, '请先选择或输入文件夹路径');
      return;
    }
    final duplicate = widget.existingRules.any(
      (f) => f.localDir.trim().toLowerCase() == dirPath.toLowerCase(),
    );
    if (duplicate) {
      NeuToast.info(context, '该文件夹已在备份任务列表中');
      return;
    }

    setState(() => _submitting = true);
    try {
      final folderName = SystemEnvHelper.folderDisplayName(dirPath)
          .replaceAll(RegExp(r'[^a-zA-Z0-9\u4e00-\u9fa5_-]'), '-');
      final ruleId =
          'folder-${folderName.isEmpty ? 'dir' : folderName}-${DateTime.now().millisecondsSinceEpoch % 100000}';
      await widget.bridge.upsertSyncRule(
        ruleId: ruleId,
        localDir: dirPath,
        targetVaultId: 'default',
        enabled: true,
      );
      if (!mounted) return;
      NeuToast.success(context, '已新建备份任务');
      Navigator.of(context).pop(true);
    } catch (err) {
      if (!mounted) return;
      setState(() => _submitting = false);
      NeuToast.error(
        context,
        '新建任务失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= NeuTokens.breakpointWide;
    final dirHint = Platform.isAndroid
        ? '/storage/emulated/0/DCIM'
        : Platform.environment['USERPROFILE'] != null
            ? '${Platform.environment['USERPROFILE']}\\Documents'
            : r'C:\Users\Documents';

    final field = NeuInsetField(
      controller: _dirController,
      label: '源文件夹',
      hint: dirHint,
      prefixIcon: Icons.folder_outlined,
      onSubmitted: (_) => _submit(),
    );
    final browseBtn = NeuButton(
      label: '浏览',
      icon: Icons.folder_open_rounded,
      onPressed: _submitting ? null : _browse,
    );

    return NeuDialog(
      title: '新建备份任务',
      showCloseButton: !_submitting,
      subtitle: '选择一个本地文件夹。添加后将自动启用增量备份。',
      maxWidth: 500,
      actions: <Widget>[
        NeuButton(
          label: '取消',
          onPressed:
              _submitting ? null : () => Navigator.of(context).pop(false),
        ),
        NeuButton(
          label: '添加并启用',
          icon: Icons.check_rounded,
          tone: NeuButtonTone.primary,
          loading: _submitting,
          onPressed: _submit,
        ),
      ],
      child: isWide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Expanded(child: field),
                const SizedBox(width: NeuSpace.sm),
                browseBtn,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                field,
                const SizedBox(height: NeuSpace.sm),
                browseBtn,
              ],
            ),
    );
  }
}
