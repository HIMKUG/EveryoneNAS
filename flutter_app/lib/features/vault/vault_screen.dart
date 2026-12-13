import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/lanvault_bridge.dart';
import '../../bridge/system_env_helper.dart';
import '../../theme/nav_icons.dart';
import '../../theme/neu_theme.dart';
import '../../widgets/workspace_controls.dart';
import '../snapshots/snapshots_screen.dart';
import '../../theme/neu_toast.dart';

// 存储页：管理本机存储池、配额占比、挂载卷在线态与全库完整性巡检。
// 主任务：一眼判断各存储池剩余配额与挂载健康度，创建新池或打开池明细定位实际磁盘目录。
// 语义边界：明确区分“已设定配额”与“物理磁盘剩余容量”；全库完整性校验明确标注覆盖全部存储池。
class VaultScreen extends StatefulWidget {
  const VaultScreen({
    super.key,
    required this.bridge,
    this.onOpenSettings,
    this.onOpenServiceSettings,
  });

  final LanVaultBridge bridge;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onOpenServiceSettings;

  @override
  State<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends State<VaultScreen> {
  List<VaultSummaryModel> _vaults = const <VaultSummaryModel>[];
  bool _loading = true;
  bool _startingService = false;
  String? _loadError;
  int _refreshRequest = 0;

  @override
  void initState() {
    super.initState();
    widget.bridge.serverStateVersion.addListener(_onStateChanged);
    unawaited(_refreshVaults(silent: false));
  }

  @override
  void dispose() {
    widget.bridge.serverStateVersion.removeListener(_onStateChanged);
    super.dispose();
  }

  void _onStateChanged() {
    if (!mounted) return;
    unawaited(_refreshVaults(silent: true));
  }

  Future<void> _refreshVaults({required bool silent}) async {
    final request = ++_refreshRequest;
    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    try {
      final list = await widget.bridge.listVaults();
      if (!mounted || request != _refreshRequest) return;
      setState(() {
        _vaults = list;
        _loadError = null;
        _loading = false;
      });
    } catch (err) {
      if (!mounted || request != _refreshRequest) return;
      final msg = LanVaultBridge.formatUserError(err);
      setState(() {
        _loadError = msg;
        _loading = false;
      });
      if (!silent) {
        NeuToast.error(context, msg);
      }
    }
  }

  Future<void> _ensureServiceRunning() async {
    if (widget.bridge.serverRunningNotifier.value || _startingService) return;
    setState(() => _startingService = true);
    try {
      final port = await widget.bridge.autostartLocalServer();
      if (!mounted) return;
      if (port != null) {
        NeuToast.success(context, '本地存储服务已就绪（:$port）');
        await _refreshVaults(silent: true);
      } else {
        NeuToast.info(context, '请先在设置中确认本地存储目录');
        (widget.onOpenServiceSettings??widget.onOpenSettings)?.call();
      }
    } catch (err) {
      if (!mounted) return;
      NeuToast.error(context, LanVaultBridge.formatUserError(err));
    } finally {
      if (mounted) setState(() => _startingService = false);
    }
  }

  Future<void> _openCreateVaultDialog() async {
    if (!widget.bridge.serverRunningNotifier.value) {
      await _ensureServiceRunning();
      if (!mounted || !widget.bridge.serverRunningNotifier.value) return;
    }

    final nameController = TextEditingController();
    final pathController = TextEditingController();
    final extraPathController = TextEditingController();
    final quotaController = TextEditingController(text: '100');
    var poolMode = PoolMode.single;
    var submitting = false;
    String? nameError;
    String? pathError;
    String? quotaError;
    String? extraPathError;

    await showNeuDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return NeuDialog(
              title: '新建存储池',
              subtitle: '选择保存位置和容量。使用双盘镜像时，两个目录应位于不同的物理磁盘。',
              maxWidth: 510,
              showCloseButton: !submitting,
              actions: <Widget>[
                NeuButton(
                  label: '取消',
                  onPressed:
                      submitting ? null : () => Navigator.of(dialogCtx).pop(),
                ),
                NeuButton(
                  label: '创建存储池',
                  glyph: AppIconGlyph.plus,
                  tone: NeuButtonTone.primary,
                  loading: submitting,
                  onPressed: submitting
                      ? null
                      : () async {
                          final name = nameController.text.trim();
                          final mountPath = pathController.text.trim();
                          final quotaGb =
                              int.tryParse(quotaController.text.trim()) ?? 0;
                          final extraPath = extraPathController.text.trim();
                          final needsExtraVolume = poolMode != PoolMode.single;

                          String? nextNameErr;
                          String? nextPathErr;
                          String? nextQuotaErr;
                          String? nextExtraErr;

                          if (name.isEmpty) {
                            nextNameErr = '请输入存储池名称';
                          }
                          if (mountPath.isEmpty) {
                            nextPathErr = '请选择存储目录';
                          }
                          if (quotaGb <= 0) {
                            nextQuotaErr = '容量配额必须大于 0 GB';
                          }
                          if (needsExtraVolume && extraPath.isEmpty) {
                            nextExtraErr = poolMode == PoolMode.mirrorRaid1
                                ? '双盘镜像模式需要选择第二块磁盘目录'
                                : '多盘串联模式需要选择要追加的磁盘目录';
                          } else if (poolMode == PoolMode.mirrorRaid1) {
                            final k1 =
                                SystemEnvHelper.extractDriveKey(mountPath);
                            final k2 =
                                SystemEnvHelper.extractDriveKey(extraPath);
                            if (k1 != null && k1 == k2) {
                              nextExtraErr = '双盘镜像需位于不同物理磁盘';
                            }
                          }

                          if (nextNameErr != null ||
                              nextPathErr != null ||
                              nextQuotaErr != null ||
                              nextExtraErr != null) {
                            setDialogState(() {
                              nameError = nextNameErr;
                              pathError = nextPathErr;
                              quotaError = nextQuotaErr;
                              extraPathError = nextExtraErr;
                            });
                            return;
                          }
                          setDialogState(() {
                            nameError = null;
                            pathError = null;
                            quotaError = null;
                            extraPathError = null;
                            submitting = true;
                          });
                          try {
                            await widget.bridge.createVault(
                              name: name,
                              mountPath: mountPath,
                              poolMode: poolMode,
                              quotaGb: quotaGb,
                              e2eeEnabled: true,
                              extraMountPath:
                                  needsExtraVolume ? extraPath : null,
                            );
                            if (dialogCtx.mounted) {
                              Navigator.of(dialogCtx).pop();
                            }
                            if (mounted) {
                              NeuToast.success(this.context, '已创建存储池「$name」');
                              await _refreshVaults(silent: true);
                            }
                          } catch (err) {
                            if (dialogCtx.mounted) {
                              setDialogState(() => submitting = false);
                            }
                            if (mounted) {
                              NeuToast.error(
                                this.context,
                                LanVaultBridge.formatUserError(err),
                              );
                            }
                          }
                        },
                ),
              ],
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  NeuInsetField(
                    controller: nameController,
                    label: '存储池名称',
                    hint: '例如：家庭照片库',
                    errorText: nameError,
                    prefixIcon: Icons.layers_outlined,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Expanded(
                        child: NeuInsetField(
                          controller: pathController,
                          label: '存储目录',
                          hint: Platform.isAndroid
                              ? '/storage/emulated/0/EveryoneNAS'
                              : r'D:\EveryoneNAS',
                          errorText: pathError,
                          prefixIcon: Icons.folder_outlined,
                        ),
                      ),
                      const SizedBox(width: 8),
                      NeuButton(
                        label: '选择',
                        onPressed: submitting
                            ? null
                            : () async {
                                try {
                                  final picked =
                                      await widget.bridge.pickDirectory(
                                    description: '选择存储池目录',
                                  );
                                  if (dialogCtx.mounted &&
                                      picked != null &&
                                      picked.isNotEmpty) {
                                    pathController.text = picked;
                                    setDialogState(() => pathError = null);
                                  }
                                } catch (err) {
                                  if (mounted) {
                                    NeuToast.error(
                                      this.context,
                                      LanVaultBridge.formatUserError(err),
                                    );
                                  }
                                }
                              },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  NeuInsetField(
                    controller: quotaController,
                    label: '容量配额 (GB)',
                    hint: '100',
                    errorText: quotaError,
                    keyboardType: TextInputType.number,
                    prefixIcon: Icons.data_usage_rounded,
                  ),
                  if (!Platform.isAndroid) ...<Widget>[
                    const SizedBox(height: 14),
                    Text(
                      '存储模式',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            fontSize: 12.5,
                            color: NeuTheme.of(context).textPrimary,
                          ),
                    ),
                    const SizedBox(height: WorkspaceSpacing.labelGap),
                    NeuSegmentedControl<PoolMode>(
                      semanticLabel: '存储模式',
                      enabled: !submitting,
                      value: poolMode,
                      onChanged: (v) => setDialogState(() => poolMode = v),
                      segments: const <NeuSegment<PoolMode>>[
                        NeuSegment<PoolMode>(
                            value: PoolMode.single, label: '单盘模式'),
                        NeuSegment<PoolMode>(
                            value: PoolMode.striped, label: '多盘串联'),
                        NeuSegment<PoolMode>(
                            value: PoolMode.mirrorRaid1, label: '双盘镜像'),
                      ],
                    ),
                    if (poolMode != PoolMode.single) ...<Widget>[
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: <Widget>[
                          Expanded(
                            child: NeuInsetField(
                              controller: extraPathController,
                              label: poolMode == PoolMode.striped
                                  ? '追加磁盘目录'
                                  : '第二磁盘目录',
                              hint: poolMode == PoolMode.striped
                                  ? r'E:\EveryoneNAS_Ext'
                                  : r'E:\EveryoneNAS_Mirror',
                              errorText: extraPathError,
                              prefixIcon: Icons.folder_copy_outlined,
                            ),
                          ),
                          const SizedBox(width: 8),
                          NeuButton(
                            label: '选择',
                            onPressed: submitting
                                ? null
                                : () async {
                                    try {
                                      final picked =
                                          await widget.bridge.pickDirectory(
                                        description: poolMode == PoolMode.striped
                                            ? '选择要追加到存储池的磁盘目录'
                                            : '选择镜像盘目录',
                                      );
                                      if (dialogCtx.mounted &&
                                          picked != null &&
                                          picked.isNotEmpty) {
                                        extraPathController.text = picked;
                                        setDialogState(
                                            () => extraPathError = null);
                                      }
                                    } catch (err) {
                                      if (mounted) {
                                        NeuToast.error(
                                          this.context,
                                          LanVaultBridge.formatUserError(err),
                                        );
                                      }
                                    }
                                  },
                          ),
                        ],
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

    unawaited(Future<void>.delayed(const Duration(milliseconds: 350), () {
      nameController.dispose();
      pathController.dispose();
      extraPathController.dispose();
      quotaController.dispose();
    }));
  }

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final isWide = MediaQuery.sizeOf(context).width >= NeuTokens.breakpointWide;

    return ValueListenableBuilder<bool>(
      valueListenable: widget.bridge.serverRunningNotifier,
      builder: (context, running, _) {
        final totalUsed = _vaults.fold<int>(0, (s, v) => s + v.usedBytes);
        final totalQuota = _vaults.fold<int>(0, (s, v) => s + v.quotaBytes);

        return RefreshIndicator(
          onRefresh: () => _refreshVaults(silent: false),
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.all(WorkspaceSpacing.page(context)),
            child: NeuPageContainer(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  NeuPageHeader(
                    title: isWide ? '存储' : null,
                    subtitle:
                        isWide ? '管理本机的存储池、配额和挂载卷。' : '${_vaults.length} 个存储池',
                    actions: [
                      if (running && _vaults.isNotEmpty && isWide)
                        NeuButton(
                          size: ControlSize.small,
                          glyph: AppIconGlyph.shieldCheck,
                          label: '完整性校验',
                          onPressed: () => showInspector<void>(
                            context,
                            '全库完整性校验',
                            (ctx) => SnapshotsScreen(
                              bridge: widget.bridge,
                              embedded: true,
                              section: 5,
                            ),
                            scroll: true,
                          ),
                        ),
                      if (isWide)
                        NeuButton(
                          size: ControlSize.small,
                          label: '刷新',
                          glyph: AppIconGlyph.refresh,
                          loading: _loading,
                          onPressed: _loading
                              ? null
                              : () => _refreshVaults(silent: false),
                        ),
                      // 当停服、空态或加载失败横幅已承接主恢复动作时，页头新建按钮降为描边防双主按钮竞争。
                      NeuButton(
                        label: '新建存储池',
                        glyph: AppIconGlyph.plus,
                        tone: (!running || (_loadError != null && _vaults.isEmpty))
                            ? NeuButtonTone.neutral
                            : NeuButtonTone.primary,
                        onPressed: _openCreateVaultDialog,
                      ),
                    ],
                  ),
                  if (running && _vaults.isNotEmpty && !isWide) ...[
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: NeuButton(
                        size: ControlSize.small,
                        glyph: AppIconGlyph.shieldCheck,
                        label: '完整性校验',
                        onPressed: () => showInspector<void>(
                          context,
                          '全库完整性校验',
                          (ctx) => SnapshotsScreen(
                            bridge: widget.bridge,
                            embedded: true,
                            section: 5,
                          ),
                          scroll: true,
                        ),
                      ),
                    ),
                  ],
                  if (!running) ...[
                    const SizedBox(height: 16),
                    WorkspaceStatusBanner(
                      tone: NeuStatusTone.warning,
                      title: '本机存储服务尚未启动',
                      message: '启动后才能写入备份数据或创建新的存储池。',
                      action: NeuButton(
                        size: ControlSize.small,
                        label: '一键启用',
                        tone: NeuButtonTone.primary,
                        loading: _startingService,
                        onPressed: _ensureServiceRunning,
                      ),
                    ),
                  ],
                  if (_vaults.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    // 存储总览卡：集中展示全部存储池汇总配额，并清晰解释配额与物理剩余量区别。
                    NeuCard(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  '已用 ${SystemEnvHelper.formatBytes(totalUsed)} / 总配额 ${SystemEnvHelper.formatBytes(totalQuota)}',
                                  style:
                                      Theme.of(context).textTheme.titleMedium,
                                ),
                              ),
                              NeuStatusBadge(
                                label: '${_vaults.length} 个存储池',
                                tone: NeuStatusTone.neutral,
                                showDot: false,
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          NeuProgressBar(
                            value: totalQuota == 0
                                ? 0
                                : (totalUsed / totalQuota)
                                    .clamp(0, 1)
                                    .toDouble(),
                            height: 8,
                            semanticLabel: '存储总用量',
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '此处显示各存储池设定配额的合计占用；实际物理磁盘可用空间以各挂载卷所在分区的系统余量为准。',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  if (_loading && _vaults.isEmpty)
                    const NeuSkeletonCard(rows: 3)
                  else if (_loadError != null && _vaults.isEmpty)
                    NeuEmptyState(
                      icon: Icons.cloud_off_rounded,
                      title: '加载存储池失败',
                      subtitle: _loadError!,
                      action: NeuButton(
                        label: '重试',
                        glyph: AppIconGlyph.refresh,
                        tone: NeuButtonTone.primary,
                        onPressed: () =>
                            unawaited(_refreshVaults(silent: false)),
                      ),
                    )
                  else if (_vaults.isEmpty)
                    // 页头已放置唯一实心主按钮「新建存储池」，空态卡片不再叠放同名实心主按钮。
                    NeuEmptyState(
                      glyph: AppIconGlyph.storage,
                      title: '还没有存储池',
                      subtitle:
                          '点击右上角「新建存储池」指定本机目录与容量配额，即可开始接收本机与其他设备的备份数据。',
                    )
                  else ...<Widget>[
                    if (_loadError != null) ...<Widget>[
                      WorkspaceStatusBanner(
                        tone: NeuStatusTone.warning,
                        message: '刷新失败：$_loadError',
                        action: NeuButton(
                          size: ControlSize.small,
                          label: '重试',
                          onPressed: () =>
                              unawaited(_refreshVaults(silent: false)),
                        ),
                      ),
                      const SizedBox(height: NeuSpace.md),
                    ],
                    if (isWide)
                      NeuCard(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        child: Column(
                          children: <Widget>[
                            for (var i = 0; i < _vaults.length; i++) ...[
                              _VaultPoolCard(vault: _vaults[i]),
                              if (i < _vaults.length - 1)
                                Divider(height: 1, color: neu.dividerSubtle),
                            ],
                          ],
                        ),
                      )
                    else
                      Column(
                        children: <Widget>[
                          for (var i = 0; i < _vaults.length; i++) ...<Widget>[
                            NeuStaggeredFadeIn(
                              index: i,
                              child: _VaultPoolCard(vault: _vaults[i]),
                            ),
                            if (i < _vaults.length - 1)
                              const SizedBox(height: NeuSpace.md),
                          ],
                        ],
                      ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _VaultPoolCard extends StatelessWidget {
  const _VaultPoolCard({required this.vault});

  final VaultSummaryModel vault;

  String get _modeLabel => switch (vault.poolModeValue) {
        PoolMode.mirrorRaid1 => '双盘镜像',
        PoolMode.striped => '多盘串联',
        PoolMode.single => '单盘模式',
        null => '未知拓扑',
      };

  Future<void> _openFolder(BuildContext context, String path) async {
    if (path.isEmpty) return;
    try {
      if (Platform.isWindows) {
        await Process.run('explorer', <String>[path]);
      } else if (Platform.isMacOS) {
        await Process.run('open', <String>[path]);
      } else if (Platform.isLinux) {
        await Process.run('xdg-open', <String>[path]);
      } else {
        await Clipboard.setData(ClipboardData(text: path));
        if (context.mounted) NeuToast.success(context, '已复制路径：$path');
      }
    } catch (err) {
      if (context.mounted) {
        NeuToast.error(
          context,
          '无法打开目录：${LanVaultBridge.formatUserError(err)}',
        );
      }
    }
  }

  // 存储池详情侧滑抽屉：展示模式、带明确标签与行内复制按钮的存储池 ID、配额占比（进度条隐藏重复百分比）
  // 及挂载卷在线态与目录操作入口。
  Future<void> _showDetails(BuildContext context) async {
    final neu = NeuTheme.of(context);
    final ratio = vault.quotaBytes > 0
        ? (vault.usedBytes / vault.quotaBytes).clamp(0.0, 1.0)
        : 0.0;
    final offlineCount = vault.volumes.where((v) => !v.isOnline).length;
    await showInspector<void>(
        context,
        vault.name,
        (dialogContext) =>
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(
                children: <Widget>[
                  NeuStatusBadge(
                    label: _modeLabel,
                    tone: NeuStatusTone.neutral,
                    showDot: false,
                  ),
                  if (vault.e2eeEnabled) ...<Widget>[
                    const SizedBox(width: 8),
                    const NeuStatusBadge(
                      label: '端到端加密',
                      tone: NeuStatusTone.healthy,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '存储池 ID',
                          style: Theme.of(dialogContext).textTheme.labelSmall,
                        ),
                        const SizedBox(height: 2),
                        SelectableText(
                          vault.vaultId,
                          style: Theme.of(dialogContext)
                              .textTheme
                              .bodyMedium
                              ?.copyWith(color: neu.textPrimary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  NeuButton(
                    size: ControlSize.small,
                    label: '复制 ID',
                    semanticLabel: '复制存储池 ID',
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: vault.vaultId),
                      );
                      if (dialogContext.mounted) {
                        NeuToast.success(dialogContext, '已复制存储池 ID');
                      }
                    },
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Divider(height: 1, color: neu.dividerSubtle),
              const SizedBox(height: 18),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '已用 ${SystemEnvHelper.formatBytes(vault.usedBytes)} / 配额 ${SystemEnvHelper.formatBytes(vault.quotaBytes)}',
                          style: Theme.of(dialogContext).textTheme.bodyMedium,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${(ratio * 100).round()}%',
                        style: Theme.of(dialogContext)
                            .textTheme
                            .labelLarge
                            ?.copyWith(
                              color: ratio >= 0.9
                                  ? neu.danger
                                  : (ratio >= 0.75 ? neu.warning : neu.accent),
                              fontWeight: FontWeight.w500,
                            ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  // 百分比已展示于上方行尾，进度条隐藏重复百分比避免同屏叠印两次。
                  NeuProgressBar(
                    value: ratio,
                    height: 8,
                    showPercentage: false,
                    fillColor: ratio >= 0.9
                        ? neu.danger
                        : (ratio >= 0.75 ? neu.warning : null),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '此占比基于该存储池设定的容量配额，并非磁盘物理总容量。',
                    style: Theme.of(dialogContext).textTheme.labelSmall,
                  ),
                  if (offlineCount > 0) ...<Widget>[
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: NeuStatusBadge(
                        label: '$offlineCount/${vault.volumes.length} 卷离线',
                        tone: NeuStatusTone.warning,
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Text(
                    '挂载卷明细 (${vault.volumes.length})',
                    style: Theme.of(dialogContext).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  if (vault.volumes.isEmpty)
                    Text(
                      '默认存储路径',
                      style: Theme.of(dialogContext).textTheme.bodySmall,
                    )
                  else
                    for (final vol in vault.volumes) ...<Widget>[
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: neu.insetSurface,
                          borderRadius: const BorderRadius.all(
                            Radius.circular(NeuRadius.control),
                          ),
                          border: Border.all(color: neu.hairlineBorder),
                        ),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    vol.mountPath,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(dialogContext)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(color: neu.textPrimary),
                                  ),
                                  const SizedBox(height: 4),
                                  NeuStatusBadge(
                                    label: vol.isOnline ? '在线' : '离线',
                                    tone: vol.isOnline
                                        ? NeuStatusTone.healthy
                                        : NeuStatusTone.warning,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            NeuButton(
                              size: ControlSize.small,
                              glyph: Platform.isAndroid
                                  ? null
                                  : AppIconGlyph.folder,
                              icon: Platform.isAndroid
                                  ? Icons.copy_rounded
                                  : null,
                              label: Platform.isAndroid ? '复制路径' : '打开目录',
                              onPressed: () =>
                                  _openFolder(dialogContext, vol.mountPath),
                            ),
                          ],
                        ),
                      ),
                    ],
                ],
              ),
            ]));
  }

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final ratio = vault.quotaBytes > 0
        ? (vault.usedBytes / vault.quotaBytes).clamp(0.0, 1.0)
        : 0.0;
    final mountPath =
        vault.volumes.isNotEmpty ? vault.volumes.first.mountPath : '默认存储路径';
    final onlineCount = vault.volumes.where((v) => v.isOnline).length;
    final allOnline =
        vault.volumes.isEmpty || onlineCount == vault.volumes.length;
    final offlineCount = vault.volumes.length - onlineCount;

    if (MediaQuery.sizeOf(context).width >= NeuTokens.breakpointWide) {
      final theme = Theme.of(context).textTheme;
      return Semantics(
        button: true,
        label: '${vault.name}，$_modeLabel，已用 ${(ratio * 100).round()}%，点击查看详情',
        child: LightSurface(
          radius: 8,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: const BorderRadius.all(Radius.circular(8)),
              onTap: () => _showDetails(context),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 16),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: allOnline ? neu.insetSurface : neu.folderGoldSoft,
                        borderRadius:
                            const BorderRadius.all(Radius.circular(8)),
                      ),
                      child: Center(
                        child: AppSvgIcon(
                          AppIconGlyph.storage,
                          size: 18,
                          color: allOnline ? neu.textPrimary : neu.warning,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      flex: 4,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            vault.name,
                            style: theme.titleSmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 3),
                          Tooltip(
                            message: mountPath,
                            child: Text(
                              mountPath,
                              style: theme.bodySmall,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      flex: 3,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '${SystemEnvHelper.formatBytes(vault.usedBytes)} / ${SystemEnvHelper.formatBytes(vault.quotaBytes)}',
                            style: theme.labelMedium,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 7),
                          NeuProgressBar(
                            value: ratio,
                            height: 5,
                            fillColor: ratio >= 0.9
                                ? neu.danger
                                : (ratio >= 0.75 ? neu.warning : neu.accent),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 20),
                    NeuStatusBadge(
                      label: allOnline ? _modeLabel : '$offlineCount 卷离线',
                      tone: allOnline
                          ? NeuStatusTone.neutral
                          : NeuStatusTone.warning,
                      showDot: !allOnline,
                    ),
                    const SizedBox(width: 12),
                    AppSvgIcon(
                      AppIconGlyph.chevronRight,
                      size: 15,
                      strokeWidth: 1.75,
                      color: neu.slateMuted,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return NeuCard(
      padding: const EdgeInsets.all(15),
      onTap: () => _showDetails(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              NeuIconBadge(
                glyph: AppIconGlyph.storage,
                color: allOnline ? neu.textPrimary : neu.warning,
                backgroundColor:
                    allOnline ? neu.insetSurface : neu.folderGoldSoft,
                size: 38,
                iconSize: 19,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  vault.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                flex: 0,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 148),
                  child: NeuStatusBadge(
                    label: allOnline
                        ? _modeLabel
                        : '$offlineCount/${vault.volumes.length} 卷离线',
                    tone: allOnline
                        ? NeuStatusTone.neutral
                        : NeuStatusTone.warning,
                    showDot: !allOnline,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Expanded(
                child: Text(
                  '${SystemEnvHelper.formatBytes(vault.usedBytes)} / ${SystemEnvHelper.formatBytes(vault.quotaBytes)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${(ratio * 100).round()}%',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: ratio >= 0.9
                          ? neu.danger
                          : (ratio >= 0.75 ? neu.warning : neu.accent),
                      fontWeight: FontWeight.w500,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // 百分比已展示于上方行尾，进度条隐藏重复百分比避免移动端卡片上下连印两次同一数字。
          NeuProgressBar(
            value: ratio,
            height: 7,
            showPercentage: false,
            fillColor: ratio >= 0.9
                ? neu.danger
                : (ratio >= 0.75 ? neu.warning : null),
            semanticLabel: '${vault.name} 存储容量使用 ${(ratio * 100).round()}%',
          ),
          const SizedBox(height: 12),
          Text(
            mountPath,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: neu.textSecondary,
                ),
          ),
        ],
      ),
    );
  }
}
