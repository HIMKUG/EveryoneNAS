import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/lanvault_bridge.dart';
import '../../bridge/system_env_helper.dart';
import '../../theme/neu_theme.dart';
import '../../theme/neu_toast.dart';
import '../../widgets/workspace_controls.dart';
import '../library/workspace.dart';

enum _SnapshotTab { timeline, catalogArchive, scrub, restoreHistory }

class _RestoreRecord {
  const _RestoreRecord({
    required this.snapshotId,
    this.singleFile = false,
    required this.vaultId,
    required this.fileCount,
    required this.totalBytes,
    required this.outputPath,
    required this.triggeredAt,
  });

  final String snapshotId;
  final bool singleFile;
  final String vaultId;
  final int fileCount;
  final int totalBytes;
  final String outputPath;
  final DateTime triggeredAt;
}

class _BindingOptionItem {
  const _BindingOptionItem({
    required this.rule,
    required this.binding,
    required this.deviceName,
  });

  final GroupSyncRuleModel rule;
  final RuleTargetBindingModel binding;
  final String deviceName;

  String get label => '${rule.name} (${rule.modeLabel})  →  $deviceName';
}

// 历史版本与恢复页（含备份快照、文件级归档版本、全库完整性校验与本次恢复记录）。
// 主任务：按存储池与保留类型筛选并定位历史快照，核对目标位置与覆盖后果后安全恢复，
// 或按文件浏览设备组归档目录并追溯单个文件的历史版本。
// 交互边界：明确区分整库快照与单文件版本归档；未取全的分页目录显式标注“当前已加载”；
// 恢复记录诚实标明仅限本次应用运行期间；恢复前给出覆盖提示与阻塞进度窗。
class SnapshotsScreen extends StatefulWidget {
  const SnapshotsScreen({
    super.key,
    required this.bridge,
    this.embedded = false,
    this.viewSelector,
    this.section,
  });

  final LanVaultBridge bridge;
  final bool embedded;
  final Widget? viewSelector;
  final int? section;

  @override
  State<SnapshotsScreen> createState() => _SnapshotsScreenState();
}

class _SnapshotsScreenState extends State<SnapshotsScreen>
    with AutomaticKeepAliveClientMixin {
  static const String _allVaultsSentinel = '__all_vaults__';
  static const int _catalogPageSize = 50;
  static final List<_RestoreRecord> _sessionRestoreHistory = <_RestoreRecord>[];
  static BitRotScrubResultModel? _sessionLastScrubResult;

  _SnapshotTab _activeTab = _SnapshotTab.timeline;
  int _slideDirection = 1;
  List<VaultSummaryModel> _vaults = const <VaultSummaryModel>[];
  List<SnapshotSummaryModel> _snapshots = const <SnapshotSummaryModel>[];
  List<_RestoreRecord> get _restoreHistory => _sessionRestoreHistory;

  @override
  bool get wantKeepAlive => true;

  // v2 Catalog Archive state
  List<_BindingOptionItem> _bindingOptions = const <_BindingOptionItem>[];
  String? _selectedBindingId;
  bool _sourceDeletedOnly = false;
  List<CatalogEntryModel> _catalogEntries = const <CatalogEntryModel>[];
  bool _loadingCatalog = false;
  bool _loadingMoreCatalog = false;
  bool _hasMoreCatalog = false;

  String _selectedVaultId = _allVaultsSentinel;
  String _loadedVaultId = _allVaultsSentinel;
  String _selectedTierFilter = 'all';
  String? _selectedSnapshotId;
  BitRotScrubResultModel? _lastScrubResult = _sessionLastScrubResult;

  bool _loading = true;
  bool _loadFailed = false;
  bool _scrubbing = false;
  bool _restoring = false;
  int _dataRequest = 0;

  String _vaultName(String vaultId) {
    for (final v in _vaults) {
      if (v.vaultId == vaultId) return v.name;
    }
    return vaultId;
  }

  String _deviceName(String deviceId) {
    for (final p in widget.bridge.pairedPeersNotifier.value) {
      if (p.deviceId == deviceId) return p.deviceName;
    }
    return deviceId;
  }

  _SnapshotTab _section(int? id) => switch (id) {
        4 => _SnapshotTab.catalogArchive,
        5 => _SnapshotTab.scrub,
        6 => _SnapshotTab.restoreHistory,
        _ => _SnapshotTab.timeline,
      };

  @override
  void didUpdateWidget(covariant SnapshotsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.section != widget.section) {
      final next = _section(widget.section);
      if (next != _activeTab) {
        _slideDirection = next.index >= _activeTab.index ? 1 : -1;
      }
      _activeTab = next;
    }
  }

  @override
  void initState() {
    super.initState();
    _activeTab = _section(widget.section);
    _loadData();
  }

  Future<void> _loadData() async {
    final request = ++_dataRequest;
    final requestedVaultId = _selectedVaultId;
    setState(() => _loading = true);
    try {
      final vaultFilter =
          requestedVaultId == _allVaultsSentinel ? null : requestedVaultId;
      final results = await Future.wait<Object>(<Future<Object>>[
        widget.bridge.listVaults(),
        widget.bridge.listSnapshots(vaultId: vaultFilter),
        widget.bridge.listGroupRules(),
      ]);
      if (!mounted ||
          request != _dataRequest ||
          requestedVaultId != _selectedVaultId) {
        return;
      }
      final vaults = results[0] as List<VaultSummaryModel>;
      final snapshots = results[1] as List<SnapshotSummaryModel>;
      final groupRules = results[2] as List<GroupRuleViewModel>;
      final bindings = <_BindingOptionItem>[
        for (final view in groupRules)
          for (final b in view.bindings)
            _BindingOptionItem(
                rule: view.rule,
                binding: b,
                deviceName: _deviceName(b.targetDeviceId)),
      ];

      String? nextBindingId = _selectedBindingId;
      if (bindings.isEmpty) {
        nextBindingId = null;
      } else if (nextBindingId == null ||
          !bindings.any((item) => item.binding.bindingId == nextBindingId)) {
        nextBindingId = bindings.first.binding.bindingId;
      }

      setState(() {
        _vaults = vaults;
        _snapshots = snapshots;
        _loadedVaultId = requestedVaultId;
        _bindingOptions = bindings;
        _selectedBindingId = nextBindingId;
        if (snapshots.isNotEmpty &&
            (_selectedSnapshotId == null ||
                !snapshots.any((s) => s.snapshotId == _selectedSnapshotId))) {
          _selectedSnapshotId = snapshots.first.snapshotId;
        } else if (snapshots.isEmpty) {
          _selectedSnapshotId = null;
        }
        _loading = false;
        _loadFailed = false;
      });

      if (nextBindingId != null) {
        await _loadCatalogEntries(reset: true);
      } else if (mounted && request == _dataRequest) {
        setState(() {
          _catalogEntries = const <CatalogEntryModel>[];
          _hasMoreCatalog = false;
        });
      }
    } catch (err) {
      if (!mounted || request != _dataRequest) return;
      setState(() {
        _loading = false;
        _loadFailed = _snapshots.isEmpty;
        if (_selectedVaultId != _loadedVaultId) {
          _snapshots = const <SnapshotSummaryModel>[];
          _selectedSnapshotId = null;
          _loadFailed = true;
        }
      });
      NeuToast.error(
        context,
        '加载快照列表失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  int _catalogRequest = 0;

  Future<void> _loadCatalogEntries({required bool reset}) async {
    final bindingId = _selectedBindingId;
    if (bindingId == null) return;
    if (reset) {
      setState(() {
        _loadingCatalog = true;
        _loadingMoreCatalog = false;
        _catalogEntries = const [];
      });
    } else {
      if (_loadingCatalog || _loadingMoreCatalog || !_hasMoreCatalog) return;
      setState(() => _loadingMoreCatalog = true);
    }

    final request = ++_catalogRequest;
    try {
      final cursor = reset || _catalogEntries.isEmpty
          ? null
          : _catalogEntries.last.pathKey;
      final page = await widget.bridge.listBindingCatalog(
        bindingId: bindingId,
        afterPathKey: cursor,
        limit: _catalogPageSize,
        sourceDeletedOnly: _sourceDeletedOnly,
      );
      if (!mounted ||
          request != _catalogRequest ||
          bindingId != _selectedBindingId) {
        return;
      }
      setState(() {
        _catalogEntries =
            reset ? page : <CatalogEntryModel>[..._catalogEntries, ...page];
        _hasMoreCatalog = page.length >= _catalogPageSize;
        _loadingCatalog = false;
        _loadingMoreCatalog = false;
      });
    } catch (err) {
      if (!mounted ||
          request != _catalogRequest ||
          bindingId != _selectedBindingId) {
        return;
      }
      setState(() {
        _loadingCatalog = false;
        _loadingMoreCatalog = false;
      });
      NeuToast.error(
        context,
        '加载归档目录失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  Future<void> _openCatalogVersionsDialog(CatalogEntryModel entry) async {
    final restored = await showNeuDialog<RestoreCatalogVersionResultModel>(
      context: context,
      builder: (dialogContext) => _CatalogVersionHistoryDialog(
        bridge: widget.bridge,
        entry: entry,
      ),
    );
    if (restored != null && mounted) {
      Library.activity(widget.bridge,
          '版本恢复 · ${restored.versionId} · ${restored.restoredBytes} B → ${restored.outputPath}');
      setState(() {
        _restoreHistory.insert(
          0,
          _RestoreRecord(
            snapshotId: restored.versionId,
            singleFile: true,
            vaultId: restored.bindingId,
            fileCount: 1,
            totalBytes: restored.restoredBytes,
            outputPath: restored.outputPath,
            triggeredAt: DateTime.now(),
          ),
        );
      });
    }
  }

  Future<void> _runBitRotScrub() async {
    setState(() => _scrubbing = true);
    try {
      final result = await widget.bridge.triggerBitRotScrub();
      if (!mounted) return;
      setState(() {
        _lastScrubResult = result;
        _sessionLastScrubResult = result;
        _scrubbing = false;
      });
      if (result.corruptedChunks == 0) {
        NeuToast.success(
          context,
          '校验完成：已检查 ${result.checkedChunks} 个数据块，未发现损坏',
        );
      } else {
        NeuToast.warning(
          context,
          '校验发现 ${result.corruptedChunks} 个损坏块，已自动修复 ${result.healedChunks} 个',
        );
      }
    } catch (err) {
      if (!mounted) return;
      setState(() => _scrubbing = false);
      NeuToast.error(
        context,
        '执行完整性校验失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  void _openSnapshotDetail(SnapshotSummaryModel snapshot) {
    showNeuDialog<void>(
      context: context,
      builder: (dialogContext) {
        return NeuDialog(
          title: '快照详情',
          subtitle: _snapshotDate(snapshot.createdAt),
          maxWidth: 480,
          actions: <Widget>[
            NeuButton(
              label: '关闭',
              onPressed: () => Navigator.of(dialogContext).pop(),
            ),
            NeuButton(
              label: '恢复此快照',
              icon: Icons.restore_rounded,
              tone: NeuButtonTone.primary,
              onPressed: () {
                Navigator.of(dialogContext).pop();
                _triggerRestore(snapshot);
              },
            ),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              NeuStatusBadge(
                  label: snapshot.retentionLabel,
                  tone: _tierTone(snapshot.retentionTier)),
              const Divider(height: 24),
              NeuKeyValueRow(
                  label: '所属存储池', value: _vaultName(snapshot.vaultId)),
              NeuKeyValueRow(
                  label: '来源设备', value: _deviceName(snapshot.deviceId)),
              const Divider(height: 20),
              NeuKeyValueRow(label: '文件数量', value: '${snapshot.fileCount} 个文件'),
              NeuKeyValueRow(
                label: '总容量',
                value: SystemEnvHelper.formatBytes(snapshot.totalBytes),
              ),
              NeuKeyValueRow(label: '快照编号', value: snapshot.snapshotId),
            ],
          ),
        );
      },
    );
  }

  Future<void> _triggerRestore(SnapshotSummaryModel snapshot) async {
    if (_restoring) return;
    try {
      final targetDir = await widget.bridge.pickDirectory(
        description: '选择快照恢复目标文件夹',
      );
      if (targetDir == null || !mounted) return;
      final confirmed = await confirmDestructive(
        context,
        title: '确认恢复快照',
        body:
            '将把快照 ${snapshot.snapshotId} 的 ${snapshot.fileCount} 个文件写入 $targetDir。'
            '目标目录中同名文件会被覆盖（不会回写源目录）。恢复期间不可中断。',
        confirmLabel: '开始恢复',
        danger: false,
      );
      if (!confirmed || !mounted) return;
      setState(() => _restoring = true);
      var progressOpen = true;
      unawaited(
        showNeuDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (dialogCtx) => PopScope(
            canPop: false,
            child: NeuDialog(
              title: '正在恢复快照',
              showCloseButton: false,
              subtitle: '正在校验并解密 ${snapshot.fileCount} 个文件。请保持窗口打开。',
              maxWidth: 400,
              actions: const <Widget>[],
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: <Widget>[
                    const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        '目标目录：$targetDir',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(dialogCtx).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ).whenComplete(() => progressOpen = false),
      );
      final RestoreSnapshotResultModel res;
      try {
        res = await widget.bridge.restoreSnapshot(
          snapshotId: snapshot.snapshotId,
          targetDir: targetDir,
        );
      } finally {
        if (progressOpen && mounted) {
          Navigator.of(context, rootNavigator: true).pop();
        }
      }
      if (!mounted) return;
      setState(() {
        _restoring = false;
        _restoreHistory.insert(
          0,
          _RestoreRecord(
            snapshotId: snapshot.snapshotId,
            vaultId: snapshot.vaultId,
            fileCount: snapshot.fileCount,
            totalBytes: res.restoredBytes,
            outputPath: res.outputPath,
            triggeredAt: DateTime.now(),
          ),
        );
      });
      Library.activity(widget.bridge,
          '快照恢复 · ${snapshot.snapshotId} · ${res.restoredBytes} B → ${res.outputPath}');
      NeuToast.success(
        context,
        '快照已恢复（${res.restoredChunks} 块，${SystemEnvHelper.formatBytes(res.restoredBytes)}）-> ${res.outputPath}',
      );
    } catch (err) {
      if (!mounted) return;
      setState(() => _restoring = false);
      NeuToast.error(
        context,
        '恢复快照失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  NeuStatusTone _tierTone(String tier) {
    return switch (tier.toLowerCase()) {
      'hourly' => NeuStatusTone.accent,
      'manual' => NeuStatusTone.neutral,
      'daily' => NeuStatusTone.accent,
      'weekly' => NeuStatusTone.healthy,
      'monthly' => NeuStatusTone.warning,
      _ => NeuStatusTone.neutral,
    };
  }

  String _formatUnixSecs(int secs) {
    if (secs <= 0) return '-';
    final dt = DateTime.fromMillisecondsSinceEpoch(secs * 1000);
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final isWide = MediaQuery.sizeOf(context).width >= NeuTokens.breakpointWide;

    final vaultOptions = <NeuDropdownOption<String>>[
      const NeuDropdownOption<String>(
        value: _allVaultsSentinel,
        label: '全部存储池',
      ),
      for (final v in _vaults)
        NeuDropdownOption<String>(
          value: v.vaultId,
          label: v.name,
        ),
    ];

    const titles = {
      _SnapshotTab.timeline: '历史版本',
      _SnapshotTab.catalogArchive: '版本归档',
      _SnapshotTab.scrub: '修复校验',
      _SnapshotTab.restoreHistory: '恢复记录',
    };
    final text = Theme.of(context).textTheme;
    final subtitle = switch (_activeTab) {
      _SnapshotTab.timeline => '按备份时间浏览快照，选择要恢复的版本。',
      _SnapshotTab.catalogArchive => '按文件追溯设备组中的历史版本。',
      _SnapshotTab.scrub => '检查本机存储池中的数据块，并尝试修复异常。',
      _SnapshotTab.restoreHistory => '查看本次使用期间恢复的文件和目标位置。',
    };
    final timeline = _activeTab == _SnapshotTab.timeline;
    final filter = NeuDropdown<String>(
        options: vaultOptions,
        value: _selectedVaultId,
        prefixIcon: Icons.layers_outlined,
        onChanged: (v) {
          if (v == null || _selectedVaultId == v) return;
          setState(() => _selectedVaultId = v);
          _loadData();
        });
    final refresh = IconButton(
        tooltip: '刷新',
        onPressed: _loading ? null : _loadData,
        icon: const Icon(Icons.refresh_rounded, size: 19));
    return SingleChildScrollView(
      key: const PageStorageKey<String>('snapshots'),
      primary: false,
      padding: widget.embedded
          ? EdgeInsets.zero
          : EdgeInsets.all(WorkspaceSpacing.page(context)),
      child: NeuPageContainer(
          child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.section == null) ...[
            NeuDropdown<_SnapshotTab>(
                prefixIcon: Icons.history_rounded,
                value: _activeTab,
                options: [
                  for (final e in titles.entries)
                    NeuDropdownOption<_SnapshotTab>(
                        value: e.key, label: e.value)
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() {
                      if (value != _activeTab) {
                        _slideDirection =
                            value.index >= _activeTab.index ? 1 : -1;
                      }
                      _activeTab = value;
                    });
                  }
                }),
            const SizedBox(height: 16),
          ],
          NeuMotionSwitcher(
            child: KeyedSubtree(
              key: ValueKey<_SnapshotTab>(_activeTab),
              child: Row(children: [
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      if (isWide && !widget.embedded)
                        Text(titles[_activeTab]!,
                            style: text.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w700, fontSize: 22)),
                      if (isWide && !widget.embedded) const SizedBox(height: 5),
                      Text(subtitle,
                          style: text.bodySmall?.copyWith(
                              color: NeuTheme.of(context).textSecondary)),
                    ])),
                if (isWide && timeline) ...[
                  const SizedBox(width: 12),
                  SizedBox(width: 196, child: filter),
                ],
                if (isWide && timeline ||
                    _activeTab == _SnapshotTab.catalogArchive)
                  refresh,
              ]),
            ),
          ),
          if (!isWide && timeline) ...[
            const SizedBox(height: 12),
            Row(children: [Expanded(child: filter), refresh]),
          ],
          if (widget.viewSelector case final selector?) ...[
            const SizedBox(height: 16),
            KeyedSubtree(
              key: const ValueKey<String>('snapshots-view-selector'),
              child: selector,
            ),
          ],
          const SizedBox(height: 20),
          NeuSlideSwitcher(
            key: const ValueKey<String>('snapshots-content-slide'),
            direction: _slideDirection,
            child: KeyedSubtree(
              key: ValueKey<_SnapshotTab>(_activeTab),
              child: switch (_activeTab) {
                _SnapshotTab.timeline => _buildTimelineView(context, isWide),
                _SnapshotTab.catalogArchive =>
                  _buildCatalogArchiveView(context, isWide),
                _SnapshotTab.scrub => _buildScrubView(context),
                _SnapshotTab.restoreHistory =>
                  _buildRestoreHistoryView(context),
              },
            ),
          )
        ],
      )),
    );
  }

  String _snapshotDate(String value) {
    final seconds = int.tryParse(value);
    return seconds == null ? value : _formatUnixSecs(seconds);
  }

  Widget _buildCatalogArchiveView(BuildContext context, bool isWide) {
    final textTheme = Theme.of(context).textTheme;
    final neu = NeuTheme.of(context);

    if (_bindingOptions.isEmpty && _loading) {
      return const NeuSkeletonCard(rows: 3);
    }
    if (_bindingOptions.isEmpty) {
      return const NeuEmptyState(
        icon: Icons.archive_outlined,
        title: '暂无设备组规则绑定',
        subtitle: '请在“设备组同步”中添加目标设备并完成一次同步。',
      );
    }

    return NeuCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (isWide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Expanded(
                  child: NeuDropdown<String>(
                    label: '归档来源',
                    prefixIcon: Icons.hub_outlined,
                    value: _selectedBindingId,
                    options: _bindingOptions
                        .map(
                          (item) => NeuDropdownOption<String>(
                            value: item.binding.bindingId,
                            label: item.label,
                            subtitle: item.rule.sourceRoot,
                          ),
                        )
                        .toList(growable: false),
                    onChanged: (val) {
                      if (val != null) {
                        setState(() => _selectedBindingId = val);
                        _loadCatalogEntries(reset: true);
                      }
                    },
                  ),
                ),
                const SizedBox(width: NeuSpace.md),
                SizedBox(
                  width: 200,
                  child: NeuSwitch(
                    title: '仅看源已删除',
                    semanticLabel: '仅查看源端已删除的归档文件',
                    value: _sourceDeletedOnly,
                    onChanged: (val) {
                      setState(() => _sourceDeletedOnly = val);
                      _loadCatalogEntries(reset: true);
                    },
                  ),
                ),
              ],
            )
          else ...<Widget>[
            NeuDropdown<String>(
              label: '归档来源',
              prefixIcon: Icons.hub_outlined,
              value: _selectedBindingId,
              options: _bindingOptions
                  .map(
                    (item) => NeuDropdownOption<String>(
                      value: item.binding.bindingId,
                      label: item.label,
                      subtitle: item.rule.sourceRoot,
                    ),
                  )
                  .toList(growable: false),
              onChanged: (val) {
                if (val != null) {
                  setState(() => _selectedBindingId = val);
                  _loadCatalogEntries(reset: true);
                }
              },
            ),
            const SizedBox(height: 10),
            NeuSwitch(
              title: '仅看源已删除',
              semanticLabel: '仅查看源端已删除的归档文件',
              value: _sourceDeletedOnly,
              onChanged: (val) {
                setState(() => _sourceDeletedOnly = val);
                _loadCatalogEntries(reset: true);
              },
            ),
          ],
          const SizedBox(height: 12),
          const WorkspaceStatusBanner(
            tone: NeuStatusTone.neutral,
            message: '请将历史版本恢复到镜像目录以外的位置，避免下次同步时被覆盖。',
          ),
          if (_catalogEntries.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              _hasMoreCatalog
                  ? '当前已加载 ${_catalogEntries.length} 条（可继续向下加载更多，筛选仅作用于服务端当前游标）'
                  : '共 ${_catalogEntries.length} 条归档条目',
              style: textTheme.labelMedium,
            ),
          ],
          const SizedBox(height: 14),
          if (_loadingCatalog && _catalogEntries.isEmpty)
            const NeuSkeletonCard(rows: 2, compact: true)
          else if (_catalogEntries.isEmpty)
            NeuEmptyState(
              icon: Icons.inventory_2_outlined,
              title: _sourceDeletedOnly ? '暂无源端已删除的文件' : '该绑定暂无归档条目',
              subtitle: _sourceDeletedOnly
                  ? '关闭“仅看源已删除”可查看全部已同步路径。'
                  : '执行一次组规则同步后，此处将展示可追溯版本的目录清单。',
            )
          else ...<Widget>[
            SizedBox(
              height: math.min(
                  _catalogEntries.length * (isWide ? 76.0 : 96.0), 480.0),
              child: ListView.separated(
                itemCount: _catalogEntries.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, i) {
                  final entry = _catalogEntries[i];
                  return Padding(
                    key: ValueKey<String>(
                      'cat_${entry.bindingId}_${entry.pathKey}',
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      children: <Widget>[
                        NeuIconBadge(
                          icon: entry.isDir
                              ? Icons.folder_rounded
                              : Icons.insert_drive_file_rounded,
                          color: entry.sourceDeleted
                              ? neu.warning
                              : (entry.isDir ? neu.folderGold : neu.accent),
                          backgroundColor: entry.sourceDeleted
                              ? neu.folderGoldSoft
                              : (entry.isDir
                                  ? neu.folderGoldSoft
                                  : neu.accentSoft),
                          radius: 10,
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
                                  Text(
                                    entry.displayPath,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.titleSmall,
                                  ),
                                  if (entry.sourceDeleted)
                                    const NeuStatusBadge(
                                      label: '源已删除',
                                      tone: NeuStatusTone.warning,
                                      showDot: false,
                                    ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${SystemEnvHelper.formatBytes(entry.size)} · 更新于 ${_formatUnixSecs(entry.updatedAt)} · 版本 ${entry.updatedRevision}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        NeuButton(
                          label: isWide ? '历史版本' : '版本',
                          icon: isWide ? Icons.history_rounded : null,
                          semanticLabel: '查看 ${entry.displayPath} 的历史版本',
                          onPressed: () => _openCatalogVersionsDialog(entry),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            if (_hasMoreCatalog) ...<Widget>[
              const SizedBox(height: 14),
              Center(
                child: NeuButton(
                  label: '加载更多条目',
                  icon: Icons.expand_more_rounded,
                  loading: _loadingMoreCatalog,
                  semanticLabel: '加载下一页目录归档条目',
                  onPressed: () => _loadCatalogEntries(reset: false),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildTimelineView(BuildContext context, bool isWide) {
    final textTheme = Theme.of(context).textTheme;
    final neu = NeuTheme.of(context);

    if (_loading && _snapshots.isEmpty) {
      return const NeuSkeletonCard(rows: 3);
    }

    if (_loadFailed && _snapshots.isEmpty) {
      return NeuEmptyState(
        icon: Icons.cloud_off_rounded,
        title: '快照列表加载失败',
        subtitle: '请检查本地服务与存储池状态后重试。',
        action: NeuButton(
          label: '重新加载',
          icon: Icons.refresh_rounded,
          onPressed: _loadData,
        ),
      );
    }

    if (_snapshots.isEmpty) {
      return const NeuEmptyState(
        icon: Icons.history_rounded,
        title: '暂无历史快照',
        subtitle: '首次备份完成后，可在这里浏览快照并恢复文件。',
      );
    }

    final filteredSnapshots = _selectedTierFilter == 'all'
        ? _snapshots
        : _snapshots
            .where((s) => s.retentionTier.toLowerCase() == _selectedTierFilter)
            .toList(growable: false);

    final selectedSnap = filteredSnapshots.isEmpty
        ? null
        : filteredSnapshots.firstWhere(
            (s) => s.snapshotId == _selectedSnapshotId,
            orElse: () => filteredSnapshots.first,
          );

    const tierOptions = <(String, String)>[
      ('all', '全部保留'),
      ('hourly', '每小时'),
      ('daily', '每日保留'),
      ('weekly', '每周保留'),
      ('monthly', '每月保留'),
    ];

    return LayoutBuilder(builder: (context, bounds) {
      final split = isWide && bounds.maxWidth >= 720;
      final list =
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        WorkspaceSectionHeader(
          title: '可恢复快照',
          count: filteredSnapshots.length,
          truncationHint: _selectedTierFilter == 'all'
              ? '默认分层保留 · 24 小时 / 7 日 / 4 周 / 6 个月'
              : '已筛选 ${filteredSnapshots.length} / ${_snapshots.length} 条',
        ),
        const SizedBox(height: 10),
        // 集合级保留策略筛选条：仅作用于当前已加载存储池快照，提供一键清除。
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            for (final (key, label) in tierOptions)
              WorkspaceFilterChip(
                label: label,
                selected: _selectedTierFilter == key,
                onTap: () => setState(() => _selectedTierFilter = key),
              ),
            if (_selectedTierFilter != 'all')
              NeuButton(
                size: ControlSize.small,
                tone: NeuButtonTone.quiet,
                label: '清除筛选',
                onPressed: () => setState(() => _selectedTierFilter = 'all'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (filteredSnapshots.isEmpty)
          NeuEmptyState(
            icon: Icons.filter_list_off_rounded,
            title: '当前保留策略下暂无快照',
            subtitle: '尝试切回「全部保留」或更换上方存储池筛选。',
            action: NeuButton(
              size: ControlSize.small,
              label: '显示全部保留',
              onPressed: () => setState(() => _selectedTierFilter = 'all'),
            ),
          )
        else
          NeuCard(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight:
                    math.max(260.0, MediaQuery.sizeOf(context).height - 320),
              ),
              child: ListView.separated(
                shrinkWrap: true,
                primary: false,
                itemCount: filteredSnapshots.length,
                separatorBuilder: (_, __) =>
                    Divider(height: 1, color: neu.dividerSubtle),
                itemBuilder: (context, i) {
                  final snap = filteredSnapshots[i];
                  final selected = selectedSnap?.snapshotId == snap.snapshotId;
                  return Semantics(
                    button: true,
                    selected: selected,
                    key: ValueKey(snap.snapshotId),
                    child: Material(
                      color: selected
                          ? Color.alphaBlend(
                              neu.accent.withValues(
                                alpha: neu.isDark ? 0.16 : 0.08,
                              ),
                              neu.surface,
                            )
                          : Colors.transparent,
                      borderRadius: const BorderRadius.all(Radius.circular(8)),
                      child: InkWell(
                        borderRadius:
                            const BorderRadius.all(Radius.circular(8)),
                        onTap: () => setState(
                          () => _selectedSnapshotId = snap.snapshotId,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 12,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Icon(
                                    selected
                                        ? Icons.radio_button_checked_rounded
                                        : Icons.radio_button_off_rounded,
                                    color:
                                        selected ? neu.accent : neu.slateMuted,
                                    size: 17,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Text(
                                          _snapshotDate(snap.createdAt),
                                          style: textTheme.titleSmall?.copyWith(
                                            fontWeight: selected
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          '${_vaultName(snap.vaultId)} · ${snap.fileCount} 个文件 · ${SystemEnvHelper.formatBytes(snap.totalBytes)}',
                                          style: textTheme.bodySmall,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        if (!split)
                                          Text('快照 ID',
                                              style: textTheme.labelSmall),
                                        if (!split)
                                          Text(
                                            snap.snapshotId,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: textTheme.labelSmall,
                                          ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  NeuStatusBadge(
                                    label: snap.retentionLabel,
                                    tone: _tierTone(snap.retentionTier),
                                    showDot: false,
                                  ),
                                ],
                              ),
                              if (!split) ...<Widget>[
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: <Widget>[
                                    NeuButton(
                                      size: ControlSize.small,
                                      label: '浏览详情',
                                      onPressed: () =>
                                          _openSnapshotDetail(snap),
                                    ),
                                    const SizedBox(width: 8),
                                    NeuButton(
                                      size: ControlSize.small,
                                      label: '恢复快照',
                                      onPressed: _restoring
                                          ? null
                                          : () => _triggerRestore(snap),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
      ]);
      if (!split || selectedSnap == null) return list;
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: list),
        const SizedBox(width: 24),
        SizedBox(
          width: (bounds.maxWidth * .36).clamp(260.0, 352.0),
          child: NeuCard(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text('版本详情', style: textTheme.titleMedium),
                    ),
                    NeuStatusBadge(
                      label: selectedSnap.retentionLabel,
                      tone: _tierTone(selectedSnap.retentionTier),
                      showDot: false,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  _snapshotDate(selectedSnap.createdAt),
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    Text('快照 ID：', style: textTheme.bodySmall),
                    Expanded(
                      child: SelectableText(
                        selectedSnap.snapshotId,
                        style: textTheme.bodySmall,
                      ),
                    ),
                    IconButton(
                      tooltip: '复制快照编号',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        Icons.copy_rounded,
                        size: 15,
                        color: neu.textSecondary,
                      ),
                      onPressed: () async {
                        await Clipboard.setData(
                          ClipboardData(text: selectedSnap.snapshotId),
                        );
                        if (context.mounted) {
                          NeuToast.success(context, '已复制快照编号');
                        }
                      },
                    ),
                  ],
                ),
                Divider(height: 22, color: neu.dividerSubtle),
                for (final (label, value) in [
                  ('存储池', _vaultName(selectedSnap.vaultId)),
                  ('来源设备', _deviceName(selectedSnap.deviceId)),
                  ('保留策略', selectedSnap.retentionLabel),
                  ('文件数量', '${selectedSnap.fileCount} 个'),
                  ('数据量', SystemEnvHelper.formatBytes(selectedSnap.totalBytes)),
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(label, style: textTheme.bodySmall),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Text(
                            value,
                            textAlign: TextAlign.end,
                            style: textTheme.bodySmall?.copyWith(
                              color: neu.textPrimary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 6),
                const WorkspaceStatusBanner(
                  tone: NeuStatusTone.neutral,
                  message: '恢复时会让你选择目标文件夹，仅覆盖该目录内同名文件，不会修改原备份源。',
                ),
                const SizedBox(height: 14),
                NeuButton(
                  size: ControlSize.large,
                  label: '恢复此快照',
                  icon: Icons.restore_rounded,
                  tone: NeuButtonTone.primary,
                  expanded: true,
                  onPressed:
                      _restoring ? null : () => _triggerRestore(selectedSnap),
                ),
              ],
            ),
          ),
        ),
      ]);
    });
  }

  Widget _buildScrubView(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final neu = NeuTheme.of(context);
    final scrub = _lastScrubResult;

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: neu.healthySoft,
                borderRadius: BorderRadius.all(Radius.circular(12)),
              ),
              child: Icon(
                Icons.health_and_safety_rounded,
                size: 24,
                color: neu.healthy,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('全库数据完整性校验', style: textTheme.titleMedium),
                  const SizedBox(height: 2),
                  Text(
                    '检查范围：本机全部已挂载存储池。逐块核对校验和，若存在镜像健康副本则尝试自动修复。',
                    style: textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        NeuButton(
          label: _scrubbing ? '正在逐块校验…' : '开始校验',
          icon: Icons.fact_check_outlined,
          tone: NeuButtonTone.primary,
          loading: _scrubbing,
          onPressed: _runBitRotScrub,
        ),
        const Divider(height: 32),
        Text('最近一次结果', style: textTheme.titleSmall),
        const SizedBox(height: 12),
        if (scrub == null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: neu.insetSurface,
              borderRadius: const BorderRadius.all(Radius.circular(12)),
            ),
            child: Text(
              '本次尚未进行校验。完成后会显示检查、损坏和修复的数据块数量。',
              style: textTheme.bodySmall,
            ),
          )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: _ScrubMetricTile(
                      label: '已校验块数',
                      value: '${scrub.checkedChunks}',
                      color: neu.accent,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _ScrubMetricTile(
                      label: '损坏块数',
                      value: '${scrub.corruptedChunks}',
                      color:
                          scrub.corruptedChunks > 0 ? neu.danger : neu.healthy,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _ScrubMetricTile(
                      label: '已自愈块数',
                      value: '${scrub.healedChunks}',
                      color: neu.healthy,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '巡检任务：${scrub.scrubId} · 状态：${switch (scrub.status.toLowerCase()) {
                  'healthy' || 'ok' => '正常',
                  'completed' => '已完成',
                  'warning' => '警告',
                  'failed' => '失败',
                  'running' => '校验中',
                  _ => '未知状态'
                }}',
                style: textTheme.bodySmall,
              ),
            ],
          ),
      ],
    );
    return widget.embedded
        ? content
        : NeuCard(
            backgroundColor: Color.lerp(neu.surface, neu.accent, .045),
            padding: const EdgeInsets.all(22),
            child: content);
  }

  Widget _buildRestoreHistoryView(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final neu = NeuTheme.of(context);
    if (_restoreHistory.isEmpty) {
      return const NeuEmptyState(
          icon: Icons.restore_rounded,
          title: '本次尚未执行恢复',
          subtitle: '从历史快照或文件归档恢复后，这里会记录本次应用运行期间的恢复路径与大小。');
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const WorkspaceStatusBanner(
          tone: NeuStatusTone.neutral,
          message: '此处展示本次会话。跨会话的恢复摘要可在「文件中心 → 活动记录」查看。',
        ),
        const SizedBox(height: 12),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: _restoreHistory.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (context, i) {
            final rec = _restoreHistory[i];
            final ts =
                '${rec.triggeredAt.hour.toString().padLeft(2, '0')}:${rec.triggeredAt.minute.toString().padLeft(2, '0')}:${rec.triggeredAt.second.toString().padLeft(2, '0')}';
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.check_circle_outline_rounded,
                    color: neu.accent,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          rec.singleFile
                              ? '单文件恢复 · 1 个文件'
                              : '快照恢复 · ${rec.fileCount} 个文件',
                          style: textTheme.titleSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '${rec.outputPath} · ${SystemEnvHelper.formatBytes(rec.totalBytes)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(ts, style: textTheme.labelMedium),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

class _CatalogVersionHistoryDialog extends StatefulWidget {
  const _CatalogVersionHistoryDialog({
    required this.bridge,
    required this.entry,
  });

  final LanVaultBridge bridge;
  final CatalogEntryModel entry;

  @override
  State<_CatalogVersionHistoryDialog> createState() =>
      _CatalogVersionHistoryDialogState();
}

class _CatalogVersionHistoryDialogState
    extends State<_CatalogVersionHistoryDialog> {
  static const int _pageSize = 30;

  List<CatalogVersionModel> _versions = const <CatalogVersionModel>[];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  bool _loadFailed = false;
  String? _restoringVersionId;

  @override
  void initState() {
    super.initState();
    _loadVersions(reset: true);
  }

  Future<void> _loadVersions({required bool reset}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _loadFailed = false;
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }

    try {
      final last = reset || _versions.isEmpty ? null : _versions.last;
      final page = await widget.bridge.listBindingVersions(
        bindingId: widget.entry.bindingId,
        pathKey: widget.entry.pathKey,
        afterArchivedAt: last?.archivedAt,
        afterVersionId: last?.versionId,
        limit: _pageSize,
      );
      if (!mounted) return;
      setState(() {
        _versions = reset ? page : <CatalogVersionModel>[..._versions, ...page];
        _hasMore = page.length >= _pageSize;
        _loading = false;
        _loadingMore = false;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
      });
      _loadFailed = true;
      NeuToast.error(
        context,
        '加载文件历史版本失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  Future<void> _restoreVersion(CatalogVersionModel version) async {
    if (_restoringVersionId != null) return;
    setState(() => _restoringVersionId = version.versionId);
    try {
      final targetDir = await widget.bridge.pickDirectory(
        description: '选择安全恢复目标目录（避免覆盖原同步目录）',
      );
      if (!mounted) return;
      if (targetDir == null ||
          !await confirmDestructive(context,
              title: '恢复此文件版本？',
              body: '将把 ${widget.entry.displayPath} 恢复至 $targetDir。同名文件可能被覆盖。',
              confirmLabel: '恢复',
              danger: false)) {
        if (mounted) setState(() => _restoringVersionId = null);
        return;
      }
      if (!mounted) return;
      final result = await widget.bridge.restoreCatalogVersion(
        bindingId: version.bindingId,
        versionId: version.versionId,
        targetDir: targetDir,
      );
      if (!mounted) return;
      NeuToast.success(
        context,
        '已恢复至 ${result.outputPath}（${SystemEnvHelper.formatBytes(result.restoredBytes)}）',
      );
      Navigator.of(context).pop(result);
    } catch (err) {
      if (!mounted) return;
      setState(() => _restoringVersionId = null);
      NeuToast.error(
        context,
        '恢复归档版本失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  String _formatTs(int secs) {
    if (secs <= 0) return '-';
    final dt = DateTime.fromMillisecondsSinceEpoch(secs * 1000);
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return NeuDialog(
      title: '文件版本',
      showCloseButton: _restoringVersionId == null,
      subtitle: widget.entry.displayPath,
      maxWidth: 520,
      actions: <Widget>[
        NeuButton(
          label: '关闭',
          semanticLabel: '关闭文件历史版本弹窗',
          onPressed: _restoringVersionId != null
              ? null
              : () => Navigator.of(context).pop(),
        ),
      ],
      child: _loading && _versions.isEmpty
          ? const NeuSkeletonCard()
          : _loadFailed && _versions.isEmpty
              ? NeuButton(
                  label: '加载失败，重试', onPressed: () => _loadVersions(reset: true))
              : _versions.isEmpty
                  ? NeuCard(
                      inset: true,
                      padding: const EdgeInsets.all(16),
                      child: Text('暂无可恢复的历史归档版本。', style: textTheme.bodySmall),
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Text('恢复时请选择镜像目录以外的位置，避免下次同步时被覆盖。',
                            style: textTheme.bodySmall),
                        const Divider(height: 22),
                        for (var i = 0; i < _versions.length; i++) ...<Widget>[
                          Builder(
                            builder: (context) {
                              final v = _versions[i];
                              final isRestoring =
                                  _restoringVersionId == v.versionId;
                              return Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 8),
                                child: Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: <Widget>[
                                          Wrap(
                                            spacing: 8,
                                            runSpacing: 4,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: <Widget>[
                                              Text(
                                                _formatTs(v.archivedAt),
                                                style: textTheme.titleSmall,
                                              ),
                                              NeuStatusBadge(
                                                label: switch (v.archiveReason
                                                    .toLowerCase()) {
                                                  'overwrite' => '覆盖',
                                                  'delete' => '删除',
                                                  'manual' => '手动归档',
                                                  'sync' => '同步',
                                                  _ => '其他归档原因'
                                                },
                                                tone: NeuStatusTone.accent,
                                                showDot: false,
                                              ),
                                              if (v.isRecycled)
                                                const NeuStatusBadge(
                                                  label: '已回收',
                                                  tone: NeuStatusTone.neutral,
                                                  showDot: false,
                                                ),
                                            ],
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${SystemEnvHelper.formatBytes(v.size)} · 版本 ${v.versionId}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: textTheme.bodySmall,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    NeuButton(
                                      label: '恢复到目录',
                                      icon: Icons.restore_rounded,
                                      loading: isRestoring,
                                      semanticLabel:
                                          '恢复版本 ${v.versionId} 到指定目录',
                                      onPressed: v.isRecycled ||
                                              _restoringVersionId != null
                                          ? null
                                          : () => _restoreVersion(v),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                          if (i < _versions.length - 1)
                            const Divider(height: 1),
                        ],
                        if (_hasMore) ...<Widget>[
                          const SizedBox(height: 10),
                          Center(
                            child: NeuButton(
                              label: '加载更早版本',
                              icon: Icons.expand_more_rounded,
                              loading: _loadingMore,
                              semanticLabel: '加载更早的历史版本',
                              onPressed: () => _loadVersions(reset: false),
                            ),
                          ),
                        ],
                      ],
                    ),
    );
  }
}

class _ScrubMetricTile extends StatelessWidget {
  const _ScrubMetricTile({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: neu.insetSurface,
        borderRadius: const BorderRadius.all(Radius.circular(12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            value,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              color: color,
              fontFeatures: const <FontFeature>[
                FontFeature.tabularFigures(),
              ],
            ),
          ),
          const SizedBox(height: 2),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}
