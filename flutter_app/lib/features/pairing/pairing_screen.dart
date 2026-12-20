import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/lanvault_bridge.dart';
import '../../bridge/window_chrome.dart';
import '../desktop/desktop_host.dart';
import '../library/qr_widget.dart';
import '../desktop/desktop_viewer.dart';
import '../../theme/motion_slide.dart';
import '../../theme/nav_icons.dart';
import '../../theme/neu_theme.dart';
import '../../theme/neu_toast.dart';
import '../../widgets/workspace_controls.dart';

part 'paired_folders.dart';

enum _DeviceTab { paired, discovered, groups, remote }

enum _PeerFilter { all, online, offline }

// 设备管理页：覆盖全部设备、设备组、添加设备（局域网发现 / 手动连接 / 本机配对信息）与远程桌面列表。
// 主任务：查看已配对设备状态并按 deviceId 进入详情、发起传输/远程协助、管理设备组或配对新设备。
// 交互边界：主动连接与被动连接分流，32 位指纹核验与解绑确认不弱化；列表状态点与在线文字常驻，
// 窄屏和触屏直接通过行点击进入详情或使用显式更多菜单，不依赖鼠标悬停。
class PairingScreen extends StatefulWidget {
  const PairingScreen({
    super.key,
    required this.bridge,
    this.section,
    this.inspectPeerIdNotifier,
    this.onSectionChanged,
    this.onSend,
  });

  final int? section;
  final ValueNotifier<String?>? inspectPeerIdNotifier;
  final ValueChanged<PairedPeerModel>? onSend;
  final ValueChanged<int>? onSectionChanged;

  final LanVaultBridge bridge;

  @override
  State<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends State<PairingScreen>
    with WidgetsBindingObserver {
  final Map<String, DiscoveredPeer> _discovered = <String, DiscoveredPeer>{};
  List<DeviceGroupViewModel> _deviceGroups = const <DeviceGroupViewModel>[];
  StreamSubscription<DiscoveredPeer>? _scanSub;
  Timer? _refreshTimer;
  Timer? _scanTimeoutTimer;

  _DeviceTab _activeTab = _DeviceTab.paired;
  int _slideDirection = 1;
  _PeerFilter _peerFilter = _PeerFilter.all;
  String? _selectedPeerId;
  bool _scanning = false;
  bool _loadingPaired = false;
  bool _loadingGroups = false;
  String? _pairedLoadError;
  String? _groupsLoadError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _activeTab = _DeviceTab.values[widget.section ?? 0];
    widget.inspectPeerIdNotifier?.addListener(_onExternalInspectPeer);
    if (widget.section == 1) _scanOnEntry();
    _refreshPairedPeers();
    _refreshDeviceGroups();
    if (widget.inspectPeerIdNotifier?.value != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onExternalInspectPeer();
      });
    }
  }

  void _onExternalInspectPeer() {
    final targetId = widget.inspectPeerIdNotifier?.value;
    if (targetId == null || !mounted) return;
    widget.inspectPeerIdNotifier?.value = null;
    final peers = widget.bridge.pairedPeersNotifier.value;
    final match = peers.where((p) => p.deviceId == targetId).firstOrNull;
    setState(() {
      _selectedPeerId = targetId;
      if (_activeTab != _DeviceTab.paired) {
        _slideDirection =
            _DeviceTab.paired.index >= _activeTab.index ? 1 : -1;
      }
      _activeTab = _DeviceTab.paired;
    });
    if (match != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_inspectPeer(match));
      });
    }
  }

  void _scanOnEntry() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.section == 1 && !_scanning) _toggleScan();
    });
  }

  @override
  void didUpdateWidget(covariant PairingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.inspectPeerIdNotifier != widget.inspectPeerIdNotifier) {
      oldWidget.inspectPeerIdNotifier?.removeListener(_onExternalInspectPeer);
      widget.inspectPeerIdNotifier?.addListener(_onExternalInspectPeer);
    }
    if (oldWidget.section != widget.section) {
      if (_scanning && widget.section != 1) _stopScan();
      if (widget.section == 1 && !_scanning) _scanOnEntry();
      final next = _DeviceTab.values[widget.section ?? 0];
      if (next != _activeTab) {
        _slideDirection = next.index >= _activeTab.index ? 1 : -1;
      }
      _activeTab = next;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 定期刷新已配对列表与设备组，让"在线/离线"随握手租约（45s）及时收敛，
    // 用户不需要切页或重启就能看到两端状态一致。
    _refreshTimer ??= Timer.periodic(
      const Duration(seconds: 5),
      (_) {
        unawaited(_refreshPairedPeers(silent: true));
        unawaited(_refreshDeviceGroups(silent: true));
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 轮询在前后台之间必须停一会：此前退到后台仍按 5s 间隔打 FFI。
    if (state == AppLifecycleState.resumed) {
      _refreshTimer ??= Timer.periodic(
        const Duration(seconds: 5),
        (_) {
          unawaited(_refreshPairedPeers(silent: true));
          unawaited(_refreshDeviceGroups(silent: true));
        },
      );
      unawaited(_refreshPairedPeers(silent: true));
      unawaited(_refreshDeviceGroups(silent: true));
    } else {
      _refreshTimer?.cancel();
      _refreshTimer = null;
    }
  }

  @override
  void dispose() {
    widget.inspectPeerIdNotifier?.removeListener(_onExternalInspectPeer);
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    _refreshTimer = null;
    _scanTimeoutTimer?.cancel();
    _scanTimeoutTimer = null;
    _scanSub?.cancel();
    _scanSub = null;
    super.dispose();
  }

  void _stopScan({bool silent = true}) {
    _scanTimeoutTimer?.cancel();
    _scanTimeoutTimer = null;
    _scanSub?.cancel();
    _scanSub = null;
    if (_scanning && mounted) {
      setState(() => _scanning = false);
      if (!silent) {
        NeuToast.info(context, '已停止局域网设备扫描');
      }
    } else {
      _scanning = false;
    }
  }

  Future<void> _refreshPairedPeers({bool silent = false}) async {
    if (_loadingPaired) return;
    if (!silent) {
      setState(() {
        _loadingPaired = true;
        _pairedLoadError = null;
      });
    }
    try {
      await widget.bridge.refreshPairedPeers();
      if (!mounted) return;
      setState(() {
        _loadingPaired = false;
        _pairedLoadError = null;
      });
    } catch (err) {
      if (!mounted) return;
      final message = LanVaultBridge.formatUserError(err);
      setState(() {
        _loadingPaired = false;
        _pairedLoadError = message;
      });
      if (!silent) {
        NeuToast.error(
          context,
          '读取已配对设备失败：$message',
        );
      }
    }
  }

  Future<void> _refreshDeviceGroups({bool silent = false}) async {
    if (_loadingGroups) return;
    if (!silent) {
      setState(() {
        _loadingGroups = true;
        _groupsLoadError = null;
      });
    }
    try {
      final groups = await widget.bridge.listDeviceGroups();
      if (!mounted) return;
      setState(() {
        _deviceGroups = groups;
        _loadingGroups = false;
        _groupsLoadError = null;
      });
    } catch (err) {
      if (!mounted) return;
      final message = LanVaultBridge.formatUserError(err);
      setState(() {
        _loadingGroups = false;
        _groupsLoadError = message;
      });
      if (!silent) {
        NeuToast.error(
          context,
          '读取设备组失败：$message',
        );
      }
    }
  }

  void _toggleScan() {
    if (_scanning) {
      _stopScan(silent: false);
      return;
    }
    _scanTimeoutTimer?.cancel();
    _scanTimeoutTimer = Timer(const Duration(seconds: 20), () {
      if (!mounted || !_scanning) return;
      _stopScan(silent: true);
      NeuToast.info(context, '局域网扫描已完成，如需继续可点击重新扫描');
    });

    setState(() {
      _scanning = true;
      _activeTab = _DeviceTab.discovered;
    });

    try {
      _scanSub = widget.bridge.startMdnsScan().listen(
        (peer) {
          if (!mounted) return;
          setState(() => _discovered[peer.deviceId] = peer);
        },
        onError: (Object err) {
          _stopScan(silent: true);
          if (!mounted) return;
          NeuToast.error(
              context, '扫描失败：${LanVaultBridge.formatUserError(err)}');
        },
        onDone: () {
          _stopScan(silent: true);
        },
        cancelOnError: true,
      );
    } catch (err) {
      _stopScan(silent: true);
      if (mounted) {
        NeuToast.error(
            context, '启动扫描失败：${LanVaultBridge.formatUserError(err)}');
      }
    }
  }

  Future<void> _revokePeer(PairedPeerModel peer) async {
    final confirmed = await confirmDestructive(
      context,
      title: '解绑 ${peer.deviceName}',
      body: '该设备将失去访问本机存储池的权限，需要重新发起配对才能恢复。'
          '此操作不可撤销。',
      confirmLabel: '解绑',
    );
    if (!confirmed || !mounted) return;
    try {
      final revoked = await widget.bridge.revokePairedPeer(peer.deviceId);
      if (!mounted) return;
      if (revoked) {
        if (_selectedPeerId == peer.deviceId) {
          setState(() => _selectedPeerId = null);
        }
        NeuToast.success(context, '已解绑设备 ${peer.deviceName}');
      } else {
        NeuToast.warning(context, '未能解绑设备，请稍后重试');
      }
    } catch (err) {
      if (!mounted) return;
      NeuToast.error(context, '解绑失败：${LanVaultBridge.formatUserError(err)}');
    }
  }

  Future<void> _openPairDialog({
    String? initialIp,
    String? initialFingerprint,
    int? initialPort,
    PairedPeerModel? existing,
    bool localOnly = false,
  }) async {
    final paired = await showNeuDialog<bool>(
      context: context,
      builder: (dialogContext) => _PairNewDeviceDialog(
        bridge: widget.bridge,
        initialIp: existing?.ip ?? initialIp,
        initialPort: existing?.port ?? initialPort,
        initialFingerprint: initialFingerprint,
        existing: existing,
        localOnly: localOnly,
      ),
    );
    if (paired == true && mounted) {
      _stopScan(silent: true);
      setState(() => _activeTab = _DeviceTab.paired);
      widget.onSectionChanged?.call(0);
      await _refreshPairedPeers();
    }
  }

  Future<void> _openCreateGroupDialog() async {
    final createdName = await showNeuDialog<String>(
      context: context,
      builder: (dialogContext) => _GroupNameDialog(
        title: '新建设备组',
        subtitle: '将多台已配对设备编入同一组，用于统一配置差异备份与镜像同步规则。',
        fieldLabel: '设备组名称',
        fieldHint: '例如：家庭工作站、工作室备份组',
        fieldIcon: Icons.group_work_outlined,
        submitLabel: '创建设备组',
        cancelSemanticLabel: '取消新建设备组',
        submitSemanticLabel: '确认创建设备组',
        onSubmit: (name) async {
          await widget.bridge.createDeviceGroup(name);
        },
      ),
    );
    if (createdName == null || !mounted) return;
    NeuToast.success(context, '已创建设备组「$createdName」');
    await _refreshDeviceGroups();
  }

  Future<void> _openRenameGroupDialog(DeviceGroupModel group) async {
    final nextName = await showNeuDialog<String>(
      context: context,
      builder: (dialogContext) => _GroupNameDialog(
        title: '重命名设备组',
        initialName: group.name,
        fieldLabel: '新名称',
        fieldHint: '输入新的设备组名称',
        fieldIcon: Icons.edit_outlined,
        submitLabel: '保存名称',
        cancelSemanticLabel: '取消重命名设备组',
        submitSemanticLabel: '保存设备组新名称',
        onSubmit: (name) async {
          if (name == group.name) return;
          await widget.bridge.renameDeviceGroup(
            groupId: group.groupId,
            name: name,
          );
        },
      ),
    );
    if (nextName == null || nextName == group.name || !mounted) return;
    NeuToast.success(context, '设备组已重命名为「$nextName」');
    await _refreshDeviceGroups();
  }

  Future<void> _confirmDeleteGroup(DeviceGroupModel group) async {
    final confirmed = await confirmDestructive(
      context,
      title: '删除设备组「${group.name}」',
      body: '删除设备组后，该组关联的所有同步与镜像规则将被自动停用，不会继续自动执行；'
          '但已有备份数据与历史版本归档将完整保留，仍可随时执行恢复。',
      confirmLabel: '确认删除',
    );
    if (!confirmed || !mounted) return;

    try {
      await widget.bridge.deleteDeviceGroup(group.groupId);
      if (!mounted) return;
      NeuToast.info(context, '已删除设备组「${group.name}」，关联规则已停用');
      await _refreshDeviceGroups();
    } catch (err) {
      if (!mounted) return;
      NeuToast.error(
        context,
        '删除设备组失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  Future<void> _openAddMemberDialog(
    DeviceGroupViewModel groupView,
    List<PairedPeerModel> pairedPeers,
  ) async {
    final activeIds = groupView.activeMembers.map((m) => m.deviceId).toSet();
    final candidates = pairedPeers
        .where((p) => !activeIds.contains(p.deviceId))
        .toList(growable: false);
    if (candidates.isEmpty) {
      NeuToast.info(context, '所有已配对设备均已在该设备组中');
      return;
    }

    String? selectedDeviceId = candidates.first.deviceId;
    var submitting = false;
    String? submitError;
    final added = await showNeuDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return NeuDialog(
              title: '添加成员到「${groupView.group.name}」',
              maxWidth: 440,
              showCloseButton: !submitting,
              actions: <Widget>[
                NeuButton(
                  label: '取消',
                  semanticLabel: '取消添加成员',
                  onPressed: submitting
                      ? null
                      : () => Navigator.of(dialogContext).pop(false),
                ),
                NeuButton(
                  label: '添加成员',
                  icon: Icons.person_add_alt_1_rounded,
                  tone: NeuButtonTone.primary,
                  loading: submitting,
                  semanticLabel: '确认添加成员到设备组',
                  onPressed: selectedDeviceId == null || submitting
                      ? null
                      : () async {
                          final deviceId = selectedDeviceId!;
                          setDialogState(() {
                            submitting = true;
                            submitError = null;
                          });
                          try {
                            await widget.bridge.addGroupMember(
                              groupId: groupView.group.groupId,
                              deviceId: deviceId,
                              role: 'member',
                            );
                            if (dialogContext.mounted) {
                              Navigator.of(dialogContext).pop(true);
                            }
                          } catch (err) {
                            if (dialogContext.mounted) {
                              setDialogState(() {
                                submitting = false;
                                submitError =
                                    LanVaultBridge.formatUserError(err);
                              });
                            }
                          }
                        },
                ),
              ],
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (submitError != null) ...<Widget>[
                    WorkspaceStatusBanner(
                      tone: NeuStatusTone.danger,
                      message: '添加成员失败：$submitError',
                    ),
                    const SizedBox(height: 12),
                  ],
                  NeuDropdown<String>(
                    label: '选择已配对设备',
                    prefixIcon: Icons.devices_outlined,
                    value: selectedDeviceId,
                    options: candidates
                        .map(
                          (peer) => NeuDropdownOption<String>(
                            value: peer.deviceId,
                            label: peer.displayLabel,
                            subtitle: peer.presenceLabel,
                          ),
                        )
                        .toList(growable: false),
                    onChanged: submitting
                        ? null
                        : (val) =>
                            setDialogState(() => selectedDeviceId = val),
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    if (added != true || !mounted) return;
    NeuToast.success(context, '已添加成员到「${groupView.group.name}」');
    await _refreshDeviceGroups();
  }

  Future<void> _removeMember(
    DeviceGroupModel group,
    GroupMemberModel member,
    String displayName,
  ) async {
    final confirmed = await confirmDestructive(
      context,
      title: '移除成员 $displayName',
      body: '该设备将不再属于「${group.name}」，已配置的组同步规则对它失效。'
          '设备本身与快照数据不受影响。',
      confirmLabel: '移除',
    );
    if (!confirmed || !mounted) return;
    try {
      await widget.bridge.removeGroupMember(
        groupId: group.groupId,
        deviceId: member.deviceId,
      );
      if (!mounted) return;
      NeuToast.info(context, '已从「${group.name}」移除 $displayName');
      await _refreshDeviceGroups();
    } catch (err) {
      if (!mounted) return;
      NeuToast.error(
        context,
        '移除成员失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  String _resolveDeviceLabel(
    String deviceId,
    List<PairedPeerModel> pairedPeers, {
    bool isCoordinator = false,
  }) {
    for (final peer in pairedPeers) {
      if (peer.deviceId == deviceId) {
        return peer.deviceName.trim().isEmpty
            ? peer.deviceId
            : peer.deviceName.trim();
      }
    }
    if (isCoordinator) {
      return '本机设备 ($deviceId)';
    }
    return deviceId;
  }

  (IconData, Color, Color) _deviceIcon(BuildContext context, String osType) {
    final neu = NeuTheme.of(context);
    final lower = osType.toLowerCase();
    if (lower.contains('android')) {
      return (
        Icons.android_rounded,
        neu.healthy,
        neu.healthySoft,
      );
    }
    if (lower.contains('windows') || lower.contains('win')) {
      return (
        Icons.window_rounded,
        neu.accent,
        neu.accentSoft,
      );
    }
    return (
      Icons.laptop_mac_rounded,
      neu.slateMuted,
      neu.insetSurface,
    );
  }

  void _section(int index) {
    if (_scanning && index != 1) _stopScan();
    final next = _DeviceTab.values[index];
    if (next != _activeTab) {
      _slideDirection = next.index >= _activeTab.index ? 1 : -1;
    }
    setState(() => _activeTab = next);
    widget.onSectionChanged?.call(index);
  }

  void _discover() {
    _section(1);
    if (widget.section == null && !_scanning) _toggleScan();
  }

  bool _canView(PairedPeerModel peer) =>
      peer.online && peer.osType.toLowerCase().contains('windows');
  void _view(PairedPeerModel peer) {
    if (!_canView(peer)) return;
    Navigator.of(context).push(NeuSlidePageRoute<void>(
        builder: (_) => DesktopViewer(bridge: widget.bridge, peer: peer)));
  }

  // 设备详情检查器：按 deviceId 绑定对象，展示真实在线态、可复制地址/ID、
  // 发送文件主动作、受控能力说明及危险解绑分区，桌面右侧滑出不丢失列表滚动位。
  Future<void> _inspectPeer(PairedPeerModel initialPeer) async {
    setState(() => _selectedPeerId = initialPeer.deviceId);

    await showInspector<void>(context, initialPeer.deviceName, (ctx) {
      return ValueListenableBuilder<List<PairedPeerModel>>(
        valueListenable: widget.bridge.pairedPeersNotifier,
        builder: (ctx, livePeers, _) {
          final peer = livePeers
                  .where((p) => p.deviceId == initialPeer.deviceId)
                  .firstOrNull ??
              initialPeer;
          final endpoint =
              peer.ip == null ? '未记录' : formatEndpoint(peer.ip!, peer.port);
          final isWindows = peer.osType.toLowerCase().contains('windows');
          final desktopDisabledReason = !isWindows
              ? '${peer.osType} 设备暂不支持作为远程桌面被控端。'
              : (!peer.online ? '设备当前离线，上线后可申请连接桌面。' : null);
          final n = NeuTheme.of(ctx);
          final t = Theme.of(ctx).textTheme;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  NeuStatusBadge(
                    label: peer.presenceLabel,
                    tone: peer.online
                        ? NeuStatusTone.healthy
                        : NeuStatusTone.neutral,
                  ),
                  const SizedBox(width: 8),
                  NeuStatusBadge(
                    label: peer.osType,
                    tone: NeuStatusTone.neutral,
                    showDot: false,
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: <Widget>[
                  if (widget.onSend != null)
                    NeuButton(
                      label: '发送文件',
                      icon: Icons.send_rounded,
                      tone: NeuButtonTone.primary,
                      onPressed: () {
                        Navigator.pop(ctx);
                        widget.onSend!(peer);
                      },
                    ),
                  NeuButton(
                    label: '申请连接桌面',
                    glyph: AppIconGlyph.remoteDesktop,
                    onPressed: _canView(peer)
                        ? () {
                            Navigator.pop(ctx);
                            _view(peer);
                          }
                        : null,
                  ),
                ],
              ),
              if (desktopDisabledReason != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(desktopDisabledReason, style: t.bodySmall),
              ],
              const SizedBox(height: 22),
              Divider(height: 1, color: n.dividerSubtle),
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('连接地址', style: t.labelMedium),
                        const SizedBox(height: 4),
                        SelectableText(endpoint, style: t.bodyMedium),
                      ],
                    ),
                  ),
                  if (peer.ip != null)
                    NeuButton(
                      size: ControlSize.small,
                      label: '复制',
                      semanticLabel: '复制连接地址',
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: endpoint));
                        if (ctx.mounted) NeuToast.success(ctx, '已复制连接地址');
                      },
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('设备 ID', style: t.labelMedium),
                        const SizedBox(height: 4),
                        SelectableText(peer.deviceId, style: t.bodyMedium),
                      ],
                    ),
                  ),
                  NeuButton(
                    size: ControlSize.small,
                    label: '复制',
                    semanticLabel: '复制设备 ID',
                    onPressed: () async {
                      await Clipboard.setData(
                          ClipboardData(text: peer.deviceId));
                      if (ctx.mounted) NeuToast.success(ctx, '已复制设备 ID');
                    },
                  ),
                ],
              ),
              const SizedBox(height: 22),
              Divider(height: 1, color: n.dividerSubtle),
              const SizedBox(height: 12),
              WorkspaceObjectRow(
                title: '连接与双向目录',
                subtitle: '备用直连、中继和指定目录授权',
                showChevron: true,
                minHeight: 56,
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                onTap: () {
                  Navigator.pop(ctx);
                  showInspector<void>(context, peer.deviceName,
                      (_) => _PeerFolders(bridge: widget.bridge, peer: peer));
                },
              ),
              WorkspaceObjectRow(
                title: '更改连接地址',
                subtitle: '沿用已保存指纹验证设备身份后更新主机或端口',
                showChevron: true,
                minHeight: 56,
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                onTap: () {
                  Navigator.pop(ctx);
                  _openPairDialog(existing: peer);
                },
              ),
              const SizedBox(height: 28),
              Divider(height: 1, color: n.dividerSubtle),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: NeuButton(
                  size: ControlSize.small,
                  label: '解绑设备',
                  icon: Icons.link_off_rounded,
                  tone: NeuButtonTone.danger,
                  onPressed: () {
                    Navigator.pop(ctx);
                    _revokePeer(peer);
                  },
                ),
              ),
            ],
          );
        },
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= NeuTokens.breakpointWide;
    final section = widget.section ?? _activeTab.index;
    final sharing = section == 3;
    return ValueListenableBuilder<List<PairedPeerModel>>(
        valueListenable: widget.bridge.pairedPeersNotifier,
        builder: (context, peers, _) {
          final online = peers.where((p) => p.online).length;
          return SingleChildScrollView(
              key: const PageStorageKey<String>('devices'),
              padding: EdgeInsets.all(WorkspaceSpacing.page(context)),
              child: NeuPageContainer(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    if (section == 1 || (!wide && sharing))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: NeuButton(
                            size: ControlSize.small,
                            tone: NeuButtonTone.quiet,
                            glyph: AppIconGlyph.back,
                            label: '返回设备',
                            onPressed: () => _section(0),
                          ),
                        ),
                      ),
                    NeuMotionSwitcher(
                      child: KeyedSubtree(
                        key: ValueKey<int>(section),
                        child: NeuPageHeader(
                            title: wide || section == 1 || sharing
                                ? (sharing
                                    ? '远程桌面'
                                    : section == 1
                                        ? '添加设备'
                                        : '设备')
                                : null,
                            subtitle: sharing
                                ? '由对方逐次确认查看或控制权限，随时可立即停止。'
                                : section == 1
                                    ? '在同一局域网中发现附近设备，或手动连接公网/中继主机。'
                                    : section == 2
                                        ? '${_deviceGroups.length} 个设备组 · 按用途管理备份和镜像规则'
                                        : '${peers.length} 台已配对 · $online 台在线',
                            actions: [
                              if (section == 1)
                                NeuButton(
                                    label: _scanning ? '停止扫描' : '扫描局域网',
                                    icon: _scanning
                                        ? Icons.stop_rounded
                                        : Icons.radar_rounded,
                                    tone: _discovered.isEmpty && !_scanning
                                        ? NeuButtonTone.primary
                                        : NeuButtonTone.neutral,
                                    onPressed: _toggleScan),
                              if (section == 0)
                                NeuButton(
                                    label: '添加设备',
                                    glyph: AppIconGlyph.plus,
                                    tone: NeuButtonTone.primary,
                                    onPressed: _discover),
                              if (section == 2)
                                NeuButton(
                                    label: '新建设备组',
                                    glyph: AppIconGlyph.plus,
                                    tone: NeuButtonTone.primary,
                                    onPressed: _openCreateGroupDialog),
                              if (sharing && WindowChrome.isSupported)
                                NeuButton(
                                    label: '共享本机桌面',
                                    glyph: AppIconGlyph.remoteDesktop,
                                    tone: NeuButtonTone.primary,
                                    onPressed: () => Navigator.of(context).push(
                                        NeuSlidePageRoute<void>(
                                            builder: (_) => DesktopHost(
                                                bridge: widget.bridge)))),
                            ]),
                      ),
                    ),
                    const SizedBox(height: 20),
                    if (section == 0 || section == 2) ...[
                      Wrap(
                          spacing: 12,
                          runSpacing: 10,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            SizedBox(
                                width: 245,
                                child: NeuSegmentedControl<int>(
                                    value: section,
                                    semanticLabel: '设备视图',
                                    onChanged: _section,
                                    segments: const [
                                      NeuSegment(value: 0, label: '全部设备'),
                                      NeuSegment(value: 2, label: '设备组')
                                    ])),
                            if (!wide)
                              NeuButton(
                                size: ControlSize.small,
                                label: '远程桌面',
                                glyph: AppIconGlyph.remoteDesktop,
                                onPressed: () => _section(3),
                              ),
                            if (wide && section == 0 && peers.isNotEmpty) ...[
                              WorkspaceFilterChip(
                                label: '全部 ${peers.length}',
                                selected: _peerFilter == _PeerFilter.all,
                                onTap: () => setState(
                                    () => _peerFilter = _PeerFilter.all),
                              ),
                              WorkspaceFilterChip(
                                label: '在线 $online',
                                selected: _peerFilter == _PeerFilter.online,
                                onTap: () => setState(
                                    () => _peerFilter = _PeerFilter.online),
                              ),
                              WorkspaceFilterChip(
                                label: '离线 ${peers.length - online}',
                                selected: _peerFilter == _PeerFilter.offline,
                                onTap: () => setState(
                                    () => _peerFilter = _PeerFilter.offline),
                              ),
                            ],
                          ]),
                      if (!wide && section == 0 && peers.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            WorkspaceFilterChip(
                              label: '全部 ${peers.length}',
                              selected: _peerFilter == _PeerFilter.all,
                              onTap: () => setState(
                                  () => _peerFilter = _PeerFilter.all),
                            ),
                            WorkspaceFilterChip(
                              label: '在线 $online',
                              selected: _peerFilter == _PeerFilter.online,
                              onTap: () => setState(
                                  () => _peerFilter = _PeerFilter.online),
                            ),
                            WorkspaceFilterChip(
                              label: '离线 ${peers.length - online}',
                              selected: _peerFilter == _PeerFilter.offline,
                              onTap: () => setState(
                                  () => _peerFilter = _PeerFilter.offline),
                            ),
                          ],
                        ),
                      ],
                      NeuSlideSwitcher(
                        key: const ValueKey<String>('devices-section-slide'),
                        direction: _slideDirection,
                        child: KeyedSubtree(
                          key: ValueKey<int>(section),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              if (section == 0 &&
                                  _pairedLoadError != null) ...[
                                const SizedBox(height: 12),
                                WorkspaceStatusBanner(
                                  tone: NeuStatusTone.danger,
                                  message: '读取已配对设备失败：$_pairedLoadError',
                                  action: NeuButton(
                                    size: ControlSize.small,
                                    label: '重试',
                                    onPressed: () => _refreshPairedPeers(),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 16),
                              if (section == 0)
                                _buildPairedListCard(context, peers)
                              else
                                _buildDeviceGroupsSection(context, peers, wide),
                            ],
                          ),
                        ),
                      ),
                    ],
                    if (section == 1) ...[
                      WorkspaceSectionHeader(
                        title: '附近设备',
                        count: _discovered.length,
                        truncationHint: _scanning ? '正在通过 mDNS 扫描…' : null,
                      ),
                      const SizedBox(height: 10),
                      _buildDiscoveredListCard(
                          context, _discovered.values.toList(growable: false)),
                      const SizedBox(height: 24),
                      // 主动连接与被动连接意图分流：让新手一眼分清“我要连别人”还是“让别人连我”。
                      const WorkspaceSectionHeader(title: '其他连接方式'),
                      const SizedBox(height: 8),
                      NeuCard(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        child: Column(
                          children: <Widget>[
                            WorkspaceObjectRow(
                              title: '手动连接',
                              subtitle: '输入对方的 IPv4、IPv6、域名或中继地址并核对 32 位指纹',
                              leading: NeuIconBadge(
                                icon: Icons.lan_outlined,
                                size: 36,
                                iconSize: 18,
                              ),
                              showChevron: true,
                              onTap: () => _openPairDialog(),
                            ),
                            WorkspaceObjectRow(
                              title: '让其他设备连接本机',
                              subtitle: '查看并复制本机局域网 / IPv6 地址、设备指纹与 6 位配对码',
                              leading: NeuIconBadge(
                                icon: Icons.qr_code_2_rounded,
                                size: 36,
                                iconSize: 18,
                              ),
                              showChevron: true,
                              showDivider: false,
                              onTap: () => _openPairDialog(localOnly: true),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (sharing) ...[
                      const WorkspaceStatusBanner(
                        tone: NeuStatusTone.neutral,
                        message:
                            '仅在线的 Windows 电脑可作为被控端；每次连接都需对端在「共享本机桌面」页逐次批准。',
                      ),
                      const SizedBox(height: 16),
                      if (peers.isEmpty)
                        NeuEmptyState(
                            icon: Icons.desktop_windows_outlined,
                            title: '尚无可连接的设备',
                            subtitle: '先添加对方的 Windows 电脑。',
                            action: NeuButton(
                                label: '添加设备',
                                tone: NeuButtonTone.primary,
                                onPressed: _discover))
                      else
                        NeuCard(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          child: Column(
                            children: <Widget>[
                              for (var i = 0; i < peers.length; i++)
                                Builder(builder: (context) {
                                  final peer = peers[i];
                                  final canConnect = _canView(peer);
                                  final isWin = peer.osType
                                      .toLowerCase()
                                      .contains('windows');
                                  final (icon, fg, bg) =
                                      _deviceIcon(context, peer.osType);
                                  return WorkspaceObjectRow(
                                    title: peer.deviceName,
                                    subtitle:
                                        '${peer.osType} · ${peer.ip == null ? peer.deviceId : formatEndpoint(peer.ip!, peer.port)}',
                                    leading: NeuIconBadge(
                                      icon: icon,
                                      color: fg,
                                      backgroundColor: bg,
                                      size: 36,
                                      iconSize: 18,
                                    ),
                                    status: NeuStatusBadge(
                                      label: peer.presenceLabel,
                                      tone: peer.online
                                          ? NeuStatusTone.healthy
                                          : NeuStatusTone.neutral,
                                    ),
                                    trailingActions: <Widget>[
                                      if (canConnect)
                                        // 桌面页头已有唯一实心主按钮「共享本机桌面」，列表行内申请连接采用清晰描边按钮避免 N+1 主按钮竞争。
                                        NeuButton(
                                          size: ControlSize.small,
                                          tone: WindowChrome.isSupported
                                              ? NeuButtonTone.neutral
                                              : NeuButtonTone.primary,
                                          label: '申请连接',
                                          onPressed: () => _view(peer),
                                        )
                                      else
                                        Tooltip(
                                          message: isWin
                                              ? '等待设备上线后再发起连接'
                                              : '当前仅 Windows 电脑支持被控共享',
                                          child: NeuStatusBadge(
                                            label: isWin ? '等待上线' : '暂不支持被控',
                                            tone: NeuStatusTone.neutral,
                                            showDot: false,
                                          ),
                                        ),
                                    ],
                                    showDivider: i < peers.length - 1,
                                    onTap: canConnect
                                        ? () => _view(peer)
                                        : () => _inspectPeer(peer),
                                  );
                                }),
                            ],
                          ),
                        ),
                    ]
                  ])));
        });
  }

  Widget _buildDeviceGroupsSection(
    BuildContext context,
    List<PairedPeerModel> pairedPeers,
    bool isWide,
  ) {
    return Semantics(
      container: true,
      label: '设备组管理',
      child: Padding(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: WorkspaceSectionHeader(
                    title: '设备组管理',
                    count: _deviceGroups.length,
                  ),
                ),
                NeuButton(
                  size: ControlSize.small,
                  label: '刷新',
                  glyph: AppIconGlyph.refresh,
                  semanticLabel: '刷新设备组列表',
                  loading: _loadingGroups,
                  onPressed: () => _refreshDeviceGroups(),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_groupsLoadError != null) ...<Widget>[
              WorkspaceStatusBanner(
                tone: NeuStatusTone.danger,
                message: '读取设备组失败：$_groupsLoadError',
                action: NeuButton(
                  size: ControlSize.small,
                  label: '重试',
                  onPressed: () => _refreshDeviceGroups(),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (_loadingGroups && _deviceGroups.isEmpty)
              const NeuSkeletonCard(rows: 2)
            else if (_deviceGroups.isEmpty)
              const NeuEmptyState(
                icon: Icons.workspaces_outline,
                title: '暂无设备组',
                subtitle: '点击右上角“新建设备组”将本机与已配对设备编组，便于配置多目标同步规则。',
              )
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  for (var i = 0; i < _deviceGroups.length; i++) ...<Widget>[
                    _buildSingleGroupCard(
                      context,
                      _deviceGroups[i],
                      pairedPeers,
                      isWide,
                    ),
                    if (i < _deviceGroups.length - 1)
                      const SizedBox(height: 12),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSingleGroupCard(
    BuildContext context,
    DeviceGroupViewModel groupView,
    List<PairedPeerModel> pairedPeers,
    bool isWide,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final neu = NeuTheme.of(context);
    final group = groupView.group;
    final activeMembers = groupView.activeMembers;

    return Semantics(
      container: true,
      label: '设备组 ${group.name}，共 ${activeMembers.length} 名成员',
      child: NeuCard(
        key: ValueKey<String>('group_${group.groupId}'),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Wrap(
              spacing: NeuSpace.sm,
              runSpacing: NeuSpace.sm,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    NeuIconBadge(
                      icon: Icons.workspaces_rounded,
                      color: neu.accent,
                      backgroundColor: neu.accentSoft,
                      size: 38,
                      iconSize: 20,
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: <Widget>[
                              Text(group.name, style: textTheme.titleSmall),
                              NeuStatusBadge(
                                label: '${activeMembers.length} 台设备',
                                tone: NeuStatusTone.neutral,
                                showDot: false,
                              ),
                              NeuStatusBadge(
                                label: '版本 ${group.revision}',
                                tone: NeuStatusTone.accent,
                                showDot: false,
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '组 ID：${group.groupId}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: NeuSpace.xs,
                  runSpacing: NeuSpace.xs,
                  children: <Widget>[
                    NeuButton(
                      size: ControlSize.small,
                      label: '添加成员',
                      icon: Icons.person_add_alt_1_rounded,
                      semanticLabel: '向设备组 ${group.name} 添加成员',
                      onPressed: pairedPeers.isEmpty
                          ? null
                          : () => _openAddMemberDialog(groupView, pairedPeers),
                    ),
                    NeuButton(
                      size: ControlSize.small,
                      label: '重命名',
                      icon: Icons.edit_outlined,
                      semanticLabel: '重命名设备组 ${group.name}',
                      onPressed: () => _openRenameGroupDialog(group),
                    ),
                    NeuButton(
                      size: ControlSize.small,
                      label: '删除',
                      icon: Icons.delete_outline_rounded,
                      tone: NeuButtonTone.danger,
                      semanticLabel: '删除设备组 ${group.name}',
                      onPressed: () => _confirmDeleteGroup(group),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),
            if (activeMembers.isEmpty)
              Text('暂无活跃成员', style: textTheme.bodySmall)
            else
              Column(
                children: <Widget>[
                  for (var idx = 0;
                      idx < activeMembers.length;
                      idx++) ...<Widget>[
                    Builder(
                      builder: (context) {
                        final member = activeMembers[idx];
                        final memberLabel = _resolveDeviceLabel(
                          member.deviceId,
                          pairedPeers,
                          isCoordinator: member.isCoordinator,
                        );
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: <Widget>[
                              Icon(
                                member.isCoordinator
                                    ? Icons.star_rounded
                                    : Icons.devices_rounded,
                                size: 18,
                                color: member.isCoordinator
                                    ? neu.warning
                                    : neu.accent,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  memberLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.bodyMedium,
                                ),
                              ),
                              const SizedBox(width: 8),
                              NeuStatusBadge(
                                label: member.isCoordinator ? '协调者' : '成员',
                                tone: member.isCoordinator
                                    ? NeuStatusTone.warning
                                    : NeuStatusTone.neutral,
                                showDot: false,
                              ),
                              if (!member.isCoordinator) ...<Widget>[
                                const SizedBox(width: 8),
                                NeuButton(
                                  size: ControlSize.small,
                                  label: '移除',
                                  tone: NeuButtonTone.danger,
                                  semanticLabel:
                                      '从设备组 ${group.name} 移除成员 $memberLabel',
                                  onPressed: () => _removeMember(
                                    group,
                                    member,
                                    memberLabel,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
                    if (idx < activeMembers.length - 1)
                      const Divider(height: 1),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }

  // 已配对设备列表：按 deviceId 保留选中态，同名设备自动补充 ID 尾标防误选；
  // 宽屏提供行尾高频“发送”按钮与显式“···”更多菜单，窄屏保持状态可见并把操作收进详情/菜单。
  Widget _buildPairedListCard(
    BuildContext context,
    List<PairedPeerModel> peers,
  ) {
    final neu = NeuTheme.of(context);
    final wide = MediaQuery.sizeOf(context).width >= NeuTokens.breakpointWide;
    if (_loadingPaired && peers.isEmpty) {
      return const NeuSkeletonCard(rows: 3);
    }
    if (peers.isEmpty) {
      // 页头已放置唯一的主按钮“添加设备”，空态不再重复同名主 CTA；
      // 这里提供次级快捷入口“手动输入地址”，避免同屏双主按钮冲突。
      return NeuEmptyState(
        icon: Icons.devices_other_rounded,
        title: '暂无已配对设备',
        subtitle: '点击右上角“添加设备”扫描附近局域网设备，或直接手动输入地址配对。',
        action: NeuButton(
          size: ControlSize.small,
          label: '手动输入地址',
          icon: Icons.lan_outlined,
          onPressed: () => _openPairDialog(),
        ),
      );
    }

    final filtered = switch (_peerFilter) {
      _PeerFilter.all => peers,
      _PeerFilter.online =>
        peers.where((p) => p.online).toList(growable: false),
      _PeerFilter.offline =>
        peers.where((p) => !p.online).toList(growable: false),
    };
    if (filtered.isEmpty) {
      return NeuEmptyState(
        icon: Icons.filter_list_off_rounded,
        title: _peerFilter == _PeerFilter.online ? '当前没有在线设备' : '当前没有离线设备',
        subtitle: '切换筛选条件可查看全部 ${peers.length} 台已配对设备。',
        action: NeuButton(
          size: ControlSize.small,
          label: '显示全部设备',
          onPressed: () => setState(() => _peerFilter = _PeerFilter.all),
        ),
      );
    }

    // 统计同名设备，出现重名时在副标题显式展示设备 ID 防止误点。
    final nameCounts = <String, int>{};
    for (final p in peers) {
      final k = p.deviceName.trim();
      nameCounts[k] = (nameCounts[k] ?? 0) + 1;
    }

    return NeuCard(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Column(
        children: <Widget>[
          for (var i = 0; i < filtered.length; i++)
            Builder(
              key: ValueKey<String>('paired_${filtered[i].deviceId}'),
              builder: (context) {
                final peer = filtered[i];
                final hasIp = peer.ip != null && peer.ip!.isNotEmpty;
                final duplicateName =
                    (nameCounts[peer.deviceName.trim()] ?? 0) > 1;
                final (icon, fg, bg) = _deviceIcon(context, peer.osType);
                final subtitle = hasIp
                    ? '${peer.osType} · ${formatEndpoint(peer.ip!, peer.port)}'
                        '${duplicateName ? ' · ID ${peer.deviceId}' : ''}'
                    : '${peer.osType} · ID ${peer.deviceId}';

                return WorkspaceObjectRow(
                  title: peer.deviceName.trim().isEmpty
                      ? peer.deviceId
                      : peer.deviceName,
                  subtitle: subtitle,
                  subtitleTooltip: subtitle,
                  selected: _selectedPeerId == peer.deviceId,
                  leading: NeuIconBadge(
                    icon: icon,
                    color: fg,
                    backgroundColor: bg,
                    size: 36,
                    iconSize: 18,
                  ),
                  status: NeuStatusBadge(
                    label: peer.presenceLabel,
                    tone: peer.online
                        ? NeuStatusTone.healthy
                        : NeuStatusTone.neutral,
                  ),
                  trailingActions: <Widget>[
                    if (wide && widget.onSend != null)
                      NeuButton(
                        size: ControlSize.small,
                        label: '发送',
                        onPressed: () => widget.onSend!(peer),
                      ),
                    PopupMenuButton<String>(
                      tooltip: '${peer.deviceName} 设备操作',
                      icon: AppSvgIcon(
                        AppIconGlyph.more,
                        size: 16,
                        color: neu.textSecondary,
                      ),
                      onSelected: (value) {
                        if (value == 'inspect') {
                          _inspectPeer(peer);
                        } else if (value == 'send') {
                          widget.onSend?.call(peer);
                        } else if (value == 'desktop') {
                          _view(peer);
                        } else if (value == 'endpoint') {
                          _openPairDialog(existing: peer);
                        } else if (value == 'revoke') {
                          _revokePeer(peer);
                        }
                      },
                      itemBuilder: (context) => <PopupMenuEntry<String>>[
                        const PopupMenuItem<String>(
                          value: 'inspect',
                          child: Text('查看设备详情'),
                        ),
                        if (!wide && widget.onSend != null)
                          const PopupMenuItem<String>(
                            value: 'send',
                            child: Text('发送文件或消息'),
                          ),
                        if (_canView(peer))
                          const PopupMenuItem<String>(
                            value: 'desktop',
                            child: Text('申请连接桌面'),
                          ),
                        const PopupMenuItem<String>(
                          value: 'endpoint',
                          child: Text('更改连接地址'),
                        ),
                        const PopupMenuDivider(),
                        PopupMenuItem<String>(
                          value: 'revoke',
                          child: Row(
                            children: <Widget>[
                              Icon(
                                Icons.link_off_rounded,
                                size: 17,
                                color: neu.danger,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '解绑设备',
                                style: TextStyle(color: neu.danger),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                  showDivider: i < filtered.length - 1,
                  onTap: () => _inspectPeer(peer),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildDiscoveredListCard(
    BuildContext context,
    List<DiscoveredPeer> peers,
  ) {
    if (peers.isEmpty) {
      return NeuEmptyState(
        icon: Icons.radar_rounded,
        title: _scanning ? '正在搜索局域网设备…' : '尚未发现局域网设备',
        subtitle: _scanning
            ? '请确保目标设备的 EveryoneNAS 处于同一局域网并已运行。'
            : '点击“扫描局域网”以通过 mDNS 发现周边 Windows / Android 设备。',
      );
    }

    return NeuCard(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Column(
        children: <Widget>[
          for (var i = 0; i < peers.length; i++)
            Builder(
              key: ValueKey<String>('discovered_${peers[i].deviceId}'),
              builder: (context) {
                final peer = peers[i];
                final (icon, fg, bg) = _deviceIcon(context, peer.osType);
                final endpoint = formatEndpoint(peer.ip, peer.port);
                return Tooltip(
                  message: '设备指纹：${peer.fingerprint}',
                  child: WorkspaceObjectRow(
                    title: peer.deviceName,
                    subtitle: '$endpoint · 指纹 ${peer.fingerprint}',
                    leading: NeuIconBadge(
                      icon: icon,
                      color: fg,
                      backgroundColor: bg,
                      size: 36,
                      iconSize: 18,
                    ),
                    trailingActions: <Widget>[
                      NeuButton(
                        size: ControlSize.small,
                        label: '配对',
                        icon: Icons.link_rounded,
                        tone: NeuButtonTone.neutral,
                        semanticLabel: '与 ${peer.deviceName} 配对',
                        onPressed: () => _openPairDialog(
                          initialIp: peer.ip,
                          initialPort: peer.port,
                          initialFingerprint: peer.fingerprint,
                        ),
                      ),
                    ],
                    showDivider: i < peers.length - 1,
                    onTap: () => _openPairDialog(
                      initialIp: peer.ip,
                      initialPort: peer.port,
                      initialFingerprint: peer.fingerprint,
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _GroupNameDialog extends StatefulWidget {
  const _GroupNameDialog({
    required this.title,
    this.subtitle,
    this.initialName = '',
    required this.fieldLabel,
    required this.fieldHint,
    required this.fieldIcon,
    required this.submitLabel,
    required this.cancelSemanticLabel,
    required this.submitSemanticLabel,
    required this.onSubmit,
  });

  final String title;
  final String? subtitle;
  final String initialName;
  final String fieldLabel;
  final String fieldHint;
  final IconData fieldIcon;
  final String submitLabel;
  final String cancelSemanticLabel;
  final String submitSemanticLabel;
  final Future<void> Function(String name) onSubmit;

  @override
  State<_GroupNameDialog> createState() => _GroupNameDialogState();
}

class _GroupNameDialogState extends State<_GroupNameDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialName);
  bool _submitting = false;
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final name = _controller.text.trim();
    if (name.isEmpty) {
      setState(() => _errorText = '请输入设备组名称');
      return;
    }
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    try {
      await widget.onSubmit(name);
      if (mounted) Navigator.of(context).pop(name);
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorText = LanVaultBridge.formatUserError(err);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return NeuDialog(
      title: widget.title,
      subtitle: widget.subtitle,
      maxWidth: 440,
      showCloseButton: !_submitting,
      actions: <Widget>[
        NeuButton(
          label: '取消',
          semanticLabel: widget.cancelSemanticLabel,
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
        ),
        NeuButton(
          label: widget.submitLabel,
          icon: Icons.check_rounded,
          tone: NeuButtonTone.primary,
          loading: _submitting,
          semanticLabel: widget.submitSemanticLabel,
          onPressed: _submit,
        ),
      ],
      child: NeuInsetField(
        controller: _controller,
        label: widget.fieldLabel,
        hint: widget.fieldHint,
        prefixIcon: widget.fieldIcon,
        errorText: _errorText,
        enabled: !_submitting,
        onChanged: (_) {
          if (_errorText != null) setState(() => _errorText = null);
        },
        onSubmitted: (_) => _submit(),
      ),
    );
  }
}

class _PairNewDeviceDialog extends StatefulWidget {
  const _PairNewDeviceDialog({
    required this.bridge,
    this.initialIp,
    this.initialFingerprint,
    this.initialPort,
    this.existing,
    this.localOnly = false,
  });

  final LanVaultBridge bridge;
  final String? initialIp;
  final String? initialFingerprint;
  final int? initialPort;
  final PairedPeerModel? existing;
  final bool localOnly;

  @override
  State<_PairNewDeviceDialog> createState() => _PairNewDeviceDialogState();
}

class _PairNewDeviceDialogState extends State<_PairNewDeviceDialog> {
  late final TextEditingController _ipController = TextEditingController(
    text: widget.initialIp ?? '',
  );
  late final TextEditingController _portController = TextEditingController(
    text: (widget.initialPort ?? LanVaultBridge.defaultServerPort).toString(),
  );
  final TextEditingController _pinController = TextEditingController();
  late final _fingerprintController =
      TextEditingController(text: widget.initialFingerprint);

  Future<void> _importPair(bool scan) async {
    try {
      final raw = scan
          ? await const MethodChannel('com.lanvault.app/keep_alive')
              .invokeMethod<String>('scanPair')
          : (await Clipboard.getData('text/plain'))?.text;
      if (!mounted || raw == null) return;
      final info = decodePairing(raw);
      _ipController.text = info.address;
      _portController.text = info.port.toString();
      _fingerprintController.text = info.fingerprint;
      _pinController.text = info.pin;
      setState(() {
        _ipError = null;
        _portError = null;
        _fingerprintError = null;
        _pinError = null;
      });
      NeuToast.info(context, '已填入配对信息，请核对设备指纹');
    } catch (e) {
      if (mounted) NeuToast.error(context, '无法导入配对信息，请重新扫码或粘贴链接');
    }
  }

  PairingInfoModel? _localInfo;
  DualStackStatus? _stack;
  bool _loadingInfo = true;
  bool _pairing = false;
  String? _ipError;
  String? _portError;
  String? _fingerprintError;
  String? _pinError;

  @override
  void initState() {
    super.initState();
    _pinController.addListener(_onPinChanged);
    if (widget.localOnly) _loadLocalPairingInfo();
  }

  void _onPinChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _pinController.removeListener(_onPinChanged);
    _ipController.dispose();
    _portController.dispose();
    _pinController.dispose();
    _fingerprintController.dispose();
    super.dispose();
  }

  Future<void> _loadLocalPairingInfo() async {
    setState(() => _loadingInfo = true);
    try {
      final info = await widget.bridge.getPairingInfo();
      if (!mounted) return;
      setState(() {
        _localInfo = info;
        _loadingInfo = false;
      });
      if (info.serverRunning) {
        final stack = await widget.bridge.getDualStack();
        if (mounted) setState(() => _stack = stack);
      }
    } catch (err) {
      if (!mounted) return;
      setState(() => _loadingInfo = false);
      NeuToast.error(
        context,
        '读取本机配对信息失败：${LanVaultBridge.formatUserError(err)}',
      );
    }
  }

  Future<void> _submitInteractiveRequest(String address, int port) async {
    setState(() => _pairing = true);
    try {
      NeuToast.info(context, '请在对方设备确认配对');
      final pairedId =
          await widget.bridge.requestPairing(ip: address, port: port);
      if (!mounted) return;
      NeuToast.success(context, '配对成功（设备：$pairedId）');
      Navigator.of(context).pop(true);
    } catch (err) {
      if (!mounted) return;
      setState(() => _pairing = false);
      NeuToast.error(context, LanVaultBridge.formatUserError(err));
    }
  }

  Future<void> _submitPair() async {
    if (_pairing) return;
    final ip = _ipController.text.trim();
    final port = int.tryParse(_portController.text.trim());
    final pin = _pinController.text.trim();
    final fingerprint = _fingerprintController.text.trim();

    setState(() {
      _ipError = null;
      _portError = null;
      _fingerprintError = null;
      _pinError = null;
    });

    var hasError = false;
    if (ip.isEmpty || ip.contains(RegExp(r'[\s/#?@]'))) {
      _ipError = '请填写主机地址，无需协议前缀';
      hasError = true;
    }
    if (port == null || port <= 0 || port > 65535) {
      _portError = '端口需在 1–65535 之间';
      hasError = true;
    }
    if (hasError) {
      setState(() {});
      return;
    }
    final existing = widget.existing;
    if (existing != null) {
      setState(() => _pairing = true);
      try {
        await widget.bridge.updatePeerEndpoint(existing.deviceId, ip, port!);
        if (!mounted) return;
        NeuToast.success(context, '已验证原设备身份并更新地址');
        Navigator.of(context).pop(true);
      } catch (err) {
        if (!mounted) return;
        setState(() => _pairing = false);
        NeuToast.error(context, LanVaultBridge.formatUserError(err));
      }
      return;
    }
    if (!RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(fingerprint)) {
      setState(() => _fingerprintError = '需填写 32 位十六进制设备指纹');
      return;
    }
    final address = '$ip#$fingerprint';
    if (pin.isEmpty) {
      await _submitInteractiveRequest(address, port!);
      return;
    }
    if (!RegExp(r'^\d{6}$').hasMatch(pin)) {
      setState(() => _pinError = '请输入 6 位数字配对 PIN');
      return;
    }

    setState(() => _pairing = true);
    try {
      final pairedId = await widget.bridge.pairWithPin(
        ip: address,
        port: port!,
        pin: pin,
      );
      if (!mounted) return;
      NeuToast.success(context, '配对成功（设备：$pairedId）');
      Navigator.of(context).pop(true);
    } catch (err) {
      if (!mounted) return;
      setState(() => _pairing = false);
      NeuToast.error(context, '配对失败：${LanVaultBridge.formatUserError(err)}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final neu = NeuTheme.of(context);
    final info = _localInfo;
    final existing = widget.existing;
    final localFingerprint =
        Uri.tryParse(info?.pairingQrUri ?? '')?.queryParameters['fp'];

    return NeuDialog(
      title: widget.localOnly
          ? '让其他设备连接本机'
          : existing == null
              ? '连接设备'
              : '更改连接地址',
      maxWidth: 500,
      showCloseButton: !_pairing,
      actions: <Widget>[
        NeuButton(
          label: widget.localOnly ? '完成' : '取消',
          onPressed: _pairing ? null : () => Navigator.of(context).pop(false),
        ),
        if (!widget.localOnly)
          NeuButton(
            label: existing != null
                ? '验证并保存'
                : _pinController.text.trim().isEmpty
                    ? '发起配对请求'
                    : '验证 PIN 并配对',
            icon: Icons.verified_user_outlined,
            tone: NeuButtonTone.primary,
            loading: _pairing,
            onPressed: _submitPair,
          ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (widget.localOnly) ...[
            NeuCard(
              inset: true,
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text('本机配对信息', style: textTheme.titleSmall),
                      NeuStatusBadge(
                        label: _loadingInfo
                            ? '读取中…'
                            : (info?.serverRunning == true ? '等待连接' : '服务未启动'),
                        tone: _loadingInfo
                            ? NeuStatusTone.neutral
                            : (info?.serverRunning == true
                                ? NeuStatusTone.healthy
                                : NeuStatusTone.warning),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_loadingInfo)
                    Text('正在获取本机 6 位配对 PIN 与指纹…', style: textTheme.bodySmall)
                  else if (info == null)
                    WorkspaceStatusBanner(
                      tone: NeuStatusTone.warning,
                      message: '未能读取本机配对信息，请确认后台服务已启动。',
                      action: NeuButton(
                        size: ControlSize.small,
                        label: '重试',
                        onPressed: _loadLocalPairingInfo,
                      ),
                    )
                  else
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                info.pairingPin.isEmpty
                                    ? '------'
                                    : info.pairingPin.split('').join(' '),
                                style: textTheme.headlineSmall?.copyWith(
                                  color: neu.accent,
                                  letterSpacing: 3,
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '局域网地址：${info.lanIp}:${info.port}',
                                style: textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        NeuButton(
                          size: ControlSize.small,
                          label: '复制 PIN',
                          icon: Icons.copy_rounded,
                          onPressed: info.pairingPin.isEmpty
                              ? null
                              : () async {
                                  await Clipboard.setData(
                                    ClipboardData(text: info.pairingPin),
                                  );
                                  if (context.mounted) {
                                    NeuToast.success(context, '已复制本机配对 PIN');
                                  }
                                },
                        ),
                      ],
                    ),
                  if (_stack?.active == true)
                    for (final ip in _stack!.ipv6Addresses)
                      Row(
                        children: [
                          Expanded(
                              child: Text('IPv6 · $ip',
                                  style: textTheme.bodySmall)),
                          IconButton(
                            tooltip: '复制 IPv6 地址',
                            icon: const Icon(Icons.copy_rounded, size: 18),
                            onPressed: () async {
                              await Clipboard.setData(ClipboardData(text: ip));
                              if (context.mounted) {
                                NeuToast.success(context, '已复制 IPv6 地址');
                              }
                            },
                          ),
                        ],
                      ),
                  if (info != null && info.pairingQrUri.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Center(
                      child: LocalQr(
                        info.pairingQrUri,
                        semanticLabel: '本机配对二维码',
                      ),
                    ),
                    const SizedBox(height: 10),
                    NeuButton(
                      size: ControlSize.small,
                      icon: Icons.link_rounded,
                      label: '复制配对链接（含 PIN）',
                      onPressed: () async {
                        await Clipboard.setData(
                            ClipboardData(text: info.pairingQrUri));
                        if (context.mounted) {
                          NeuToast.success(context, '已复制，请只发给信任的设备');
                        }
                      },
                    ),
                  ],
                  if (localFingerprint != null) ...[
                    const SizedBox(height: 14),
                    Divider(height: 1, color: neu.dividerSubtle),
                    const SizedBox(height: 10),
                    Text(
                      '本机设备指纹（32 位十六进制）',
                      style: textTheme.labelSmall,
                    ),
                    const SizedBox(height: 4),
                    SelectableText(
                      localFingerprint,
                      style: textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        color: neu.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    NeuButton(
                      size: ControlSize.small,
                      label: '复制本机指纹',
                      icon: Icons.fingerprint,
                      onPressed: () async {
                        await Clipboard.setData(
                            ClipboardData(text: localFingerprint));
                        if (context.mounted) {
                          NeuToast.success(context, '已复制本机指纹');
                        }
                      },
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text('只向信任的人提供配对信息。', style: textTheme.bodySmall),
          ] else ...[
            if (existing == null)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (Theme.of(context).platform == TargetPlatform.android)
                    NeuButton(
                      size: ControlSize.small,
                      onPressed: () => _importPair(true),
                      icon: Icons.qr_code_scanner,
                      label: '扫码连接',
                    ),
                  NeuButton(
                    size: ControlSize.small,
                    onPressed: () => _importPair(false),
                    icon: Icons.content_paste_rounded,
                    label: '粘贴配对链接',
                  ),
                ],
              ),
            if (existing != null)
              Text('将使用已保存的指纹验证设备，验证通过后更新连接地址。', style: textTheme.bodyMedium),
            const SizedBox(height: 6),
            Text('支持局域网、公网、DDNS 和自建中继。IPv6 直连需要对端开启监听。',
                style: textTheme.bodySmall),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  flex: 3,
                  child: NeuInsetField(
                    controller: _ipController,
                    label: 'IPv4、IPv6 或域名',
                    hint: 'nas.example.com',
                    prefixIcon: Icons.lan_outlined,
                    errorText: _ipError,
                    enabled: !_pairing,
                    onChanged: (_) {
                      if (_ipError != null) setState(() => _ipError = null);
                    },
                  ),
                ),
                const SizedBox(width: NeuSpace.sm),
                Expanded(
                  flex: 2,
                  child: NeuInsetField(
                    controller: _portController,
                    label: '端口',
                    hint: '7842',
                    keyboardType: TextInputType.number,
                    errorText: _portError,
                    enabled: !_pairing,
                    onChanged: (_) {
                      if (_portError != null) setState(() => _portError = null);
                    },
                  ),
                ),
              ],
            ),
            if (existing == null) ...[
              const SizedBox(height: 12),
              NeuInsetField(
                controller: _fingerprintController,
                label: '对端设备指纹（32 位十六进制）',
                hint: '从对方设备的配对信息复制',
                prefixIcon: Icons.fingerprint,
                errorText: _fingerprintError,
                enabled: !_pairing,
                onChanged: (_) {
                  if (_fingerprintError != null) {
                    setState(() => _fingerprintError = null);
                  }
                },
              ),
              const SizedBox(height: 12),
              NeuInsetField(
                controller: _pinController,
                label: '6 位 PIN（选填）',
                hint: '留空由对方确认',
                keyboardType: TextInputType.number,
                prefixIcon: Icons.pin_outlined,
                errorText: _pinError,
                enabled: !_pairing,
                onChanged: (_) {
                  if (_pinError != null) setState(() => _pinError = null);
                },
                onSubmitted: (_) => _submitPair(),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
