import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/lanvault_bridge.dart';
import '../../bridge/system_env_helper.dart';
import '../../theme/nav_icons.dart';
import '../../theme/neu_theme.dart';
import '../../theme/neu_toast.dart';
import '../../widgets/workspace_controls.dart';

// 传输页（文本与文件对话流）。
// 主任务：明确当前收件人后一步发送文字、剪贴板或文件，实时追踪队列发送状态并在失败时就地重试。
// 布局比例：桌面（>= 840）左侧 195–238px 传输对象列表 + 右侧消息流与底部输入区；
// 窄屏/手机折叠对象栏，通过顶栏明确按钮「切换收件人」切目标，不引入假全局收件人状态。
// 状态真实性：发件箱仅提供目标/状态/失败原因，不伪造单文件上传百分比。
class ClipboardScreen extends StatefulWidget {
  const ClipboardScreen({
    super.key,
    required this.bridge,
    this.onOpenDeviceManager,
    this.composerVisible,
  });

  final LanVaultBridge bridge;
  final VoidCallback? onOpenDeviceManager;
  final ValueListenable<bool>? composerVisible;

  @override
  State<ClipboardScreen> createState() => _ClipboardScreenState();
}

class _ClipboardScreenState extends State<ClipboardScreen>
    with WidgetsBindingObserver {
  final TextEditingController _inputController = TextEditingController();
  final FocusNode _composerFocus = FocusNode(debugLabel: 'TransferComposer');
  final ScrollController _scrollController = ScrollController();
  bool _composerFocused = false;
  List<TransferHistoryModel> _history = const <TransferHistoryModel>[];
  Timer? _pollTimer;
  final _outbox = <String, OutboxMessageViewModel>{};
  final _pending = <int, _PendingChatMessage>{};
  int _nextPendingId = -1;
  bool _loading = true;
  bool _refreshing = false;
  bool _hasInitialScrolled = false;
  String? _loadError;
  final Set<String> _retryingOutboxIds = <String>{};
  String? _lastActivePeerId;
  String _lastDataSignature = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _composerFocus.addListener(_onComposerFocusChanged);
    unawaited(_refreshHistory(silent: false));
    _pollTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_refreshHistory(silent: true)),
    );
  }

  void _onComposerFocusChanged() {
    if (_composerFocus.hasFocus != _composerFocused && mounted) {
      setState(() => _composerFocused = _composerFocus.hasFocus);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 轮询在前后台之间必须停一会：此前退到后台仍按 2s 间隔打 FFI。
    if (state == AppLifecycleState.resumed) {
      _pollTimer ??= Timer.periodic(
        const Duration(seconds: 2),
        (_) => unawaited(_refreshHistory(silent: true)),
      );
      unawaited(_refreshHistory(silent: true));
    } else {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _composerFocus
      ..removeListener(_onComposerFocusChanged)
      ..dispose();
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  String _computeSignature(
    List<TransferHistoryModel> history,
    List<OutboxMessageViewModel> outgoing,
  ) {
    final hFirst = history.isEmpty
        ? ''
        : '${history.first.id}:${history.first.createdAtSecs}';
    final hLast = history.isEmpty
        ? ''
        : '${history.last.id}:${history.last.createdAtSecs}';
    final oSig = outgoing
        .map((e) => '${e.clientMsgId}:${e.overallStatus}:${e.targets.length}')
        .join(',');
    return '${history.length}|$hFirst|$hLast|$oSig';
  }

  bool _isNearBottom() {
    if (!_scrollController.hasClients) return true;
    final pos = _scrollController.position;
    return pos.maxScrollExtent - pos.pixels < 120;
  }

  Future<void> _refreshHistory({required bool silent}) async {
    if (_refreshing) return;
    _refreshing = true;
    if (!silent && mounted) setState(() => _loading = true);
    try {
      final results = await Future.wait<Object>(<Future<Object>>[
        widget.bridge.listTransferHistory(limit: 100),
        widget.bridge.listOutboxMessages(limit: 100),
      ]);
      if (!mounted) return;
      final list = results[0] as List<TransferHistoryModel>;
      final outgoing = results[1] as List<OutboxMessageViewModel>;
      final nextHistory = list.reversed.toList(growable: false);
      final nextSig = _computeSignature(nextHistory, outgoing);
      final changed = nextSig != _lastDataSignature;
      if (!changed && !_loading) {
        return;
      }
      final shouldScroll = !_hasInitialScrolled || _isNearBottom();
      _lastDataSignature = nextSig;
      setState(() {
        _history = nextHistory;
        _outbox
          ..clear()
          ..addEntries(
            outgoing.map((item) => MapEntry(item.clientMsgId, item)),
          );
        _loadError = null;
        _loading = false;
      });
      if (shouldScroll) {
        _hasInitialScrolled = true;
        _scrollToBottom();
      }
    } catch (err) {
      if (!mounted) return;
      final formatted = LanVaultBridge.formatUserError(err);
      setState(() {
        _loading = false;
        _loadError = formatted;
      });
      if (!silent) {
        NeuToast.error(context, formatted);
      }
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _sendText() async {
    final text = _inputController.text.trim();
    final peer = widget.bridge.selectedPeer;
    if (text.isEmpty || peer == null) return;
    _inputController.clear();
    await _enqueue(
      peer.deviceId,
      title: text,
      kind: 'clipboard',
      submit: () => widget.bridge.enqueueMessageText(
        targetDeviceIds: [peer.deviceId],
        text: text,
      ),
    );
  }

  Future<void> _pickAndSendFile() async {
    final peer = widget.bridge.selectedPeer;
    if (peer == null) return;
    final path = await widget.bridge.pickFile(title: '选择要发送的文件');
    if (!mounted || path == null || path.isEmpty) return;
    await _enqueue(
      peer.deviceId,
      title: SystemEnvHelper.folderDisplayName(path),
      kind: 'file',
      submit: () => widget.bridge.enqueueMessageFile(
        targetDeviceIds: [peer.deviceId],
        filePath: path,
      ),
    );
  }

  Future<void> _enqueue(
    String deviceId, {
    required String title,
    required String kind,
    required Future<OutboxMessageViewModel> Function() submit,
  }) async {
    final id = _nextPendingId--;
    final item = TransferHistoryModel(
      id: id,
      direction: 'sent',
      kind: kind,
      title: title,
      subtitle: '',
      peerName: deviceId,
      sizeBytes: 0,
      createdAtSecs: DateTime.now().millisecondsSinceEpoch ~/ 1000,
    );
    setState(() => _pending[id] = (item: item, error: null, retry: null));
    _scrollToBottom();

    Future<void> deliver() async {
      try {
        final queued = await submit();
        if (!mounted) return;
        setState(() {
          _pending.remove(id);
          _outbox[queued.clientMsgId] = queued;
        });
      } catch (err) {
        if (!mounted) return;
        final error = LanVaultBridge.formatUserError(err);
        setState(() => _pending[id] = (
              item: item,
              error: error,
              retry: () async {
                setState(() =>
                    _pending[id] = (item: item, error: null, retry: null));
                await deliver();
              },
            ));
      }
    }

    await deliver();
  }

  Future<void> _retryOutbox(String id) async {
    if (_retryingOutboxIds.contains(id)) return;
    setState(() => _retryingOutboxIds.add(id));
    try {
      await widget.bridge.retryOutboxMessage(id);
      await _refreshHistory(silent: true);
    } catch (err) {
      if (mounted) NeuToast.error(context, LanVaultBridge.formatUserError(err));
    } finally {
      if (mounted) {
        setState(() => _retryingOutboxIds.remove(id));
      }
    }
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (text.isEmpty) {
      NeuToast.info(context, '本机剪贴板为空');
      return;
    }
    _inputController.text = text;
    _inputController.selection = TextSelection.fromPosition(
      TextPosition(offset: text.length),
    );
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= NeuTokens.breakpointWide;

    return ValueListenableBuilder<List<PairedPeerModel>>(
      valueListenable: widget.bridge.pairedPeersNotifier,
      builder: (context, peers, _) {
        return ValueListenableBuilder<String?>(
          valueListenable: widget.bridge.selectedPeerIdNotifier,
          builder: (context, _, __) {
            final activePeer = widget.bridge.selectedPeer;
            if (_lastActivePeerId != activePeer?.deviceId) {
              _lastActivePeerId = activePeer?.deviceId;
              _hasInitialScrolled = false;
            }
            final filtered = (activePeer == null || peers.length <= 1)
                ? _history
                : _history.where((item) {
                    final raw = item.peerName.trim().toLowerCase();
                    if (raw.isEmpty || raw == '对端设备') return true;
                    final dName = activePeer.deviceName.trim().toLowerCase();
                    final dId = activePeer.deviceId.trim().toLowerCase();
                    final dIp = (activePeer.ip ?? '').trim().toLowerCase();
                    return raw == dName ||
                        raw == dId ||
                        (dIp.isNotEmpty && raw.contains(dIp));
                  }).toList(growable: false);

            // 去重：已完成且已落入历史记录的 outbox 发送项不再重复渲染两次。
            final historySentKeys = <String>{
              for (final item in filtered)
                if (item.direction == 'sent')
                  '${item.kind}:${item.title}:${item.createdAtSecs}',
            };

            final messages = <_ChatMessage>[
              for (final item in filtered)
                (item: item, status: null, error: null, retry: null),
              for (final pending in _pending.values)
                if (pending.item.peerName == activePeer?.deviceId)
                  (
                    item: pending.item,
                    status: pending.error == null ? '发送中' : '发送失败',
                    error: pending.error,
                    retry: pending.retry,
                  ),
              for (final outgoing in _outbox.values)
                if (outgoing.targets.any(
                        (target) => target.targetDeviceId == activePeer?.deviceId) &&
                    !(outgoing.overallStatus == 'sent' &&
                        historySentKeys.contains(
                            '${outgoing.kind}:${outgoing.title}:${outgoing.createdAt}')))
                  (
                    item: TransferHistoryModel(
                      id: outgoing.localSeq,
                      direction: 'sent',
                      kind: outgoing.kind,
                      title: outgoing.title,
                      content: outgoing.content,
                      subtitle: '',
                      peerName: activePeer!.deviceId,
                      sizeBytes: outgoing.sizeBytes,
                      createdAtSecs: outgoing.createdAt,
                    ),
                    status: switch (outgoing.overallStatus) {
                      'sent' => '已发送',
                      'failed' => '发送失败',
                      'partial_failed' => '部分发送失败',
                      'unknown' || 'unknown_legacy' => '结果未确认',
                      _ => '发送中',
                    },
                    error: outgoing.targets
                        .where((target) =>
                            target.targetDeviceId == activePeer.deviceId)
                        .first
                        .errorMessage,
                    retry: outgoing.canRetry &&
                            !_retryingOutboxIds.contains(outgoing.clientMsgId)
                        ? () => _retryOutbox(outgoing.clientMsgId)
                        : null,
                  ),
            ]..sort(
                (a, b) => a.item.createdAtSecs.compareTo(b.item.createdAtSecs));
            final chatPane = _buildChatPane(
              context,
              activePeer: activePeer,
              items: messages,
              isWide: isWide,
            );

            if (!isWide || peers.isEmpty) return chatPane;

            return Row(
              children: <Widget>[
                _buildDesktopPeerSidebar(context, peers, activePeer),
                Expanded(child: chatPane),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildDesktopPeerSidebar(
    BuildContext context,
    List<PairedPeerModel> peers,
    PairedPeerModel? activePeer,
  ) {
    final neu = NeuTheme.of(context);
    return Container(
      width: MediaQuery.sizeOf(context).width >= 1100 ? 238 : 195,
      decoration: BoxDecoration(
        color: neu.surface,
        border: Border(
          right: BorderSide(color: neu.hairlineBorder, width: 1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 10),
            child: Row(
              children: <Widget>[
                Text(
                  '传输对象',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${peers.length}',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                const Spacer(),
                IconButton(
                  tooltip: '配对新设备',
                  icon: AppSvgIcon(
                    AppIconGlyph.plus,
                    size: 16,
                    color: neu.textSecondary,
                  ),
                  onPressed: widget.onOpenDeviceManager,
                ),
              ],
            ),
          ),
          Expanded(
            child: peers.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: NeuEmptyState(
                      icon: Icons.devices_other_rounded,
                      title: '暂无设备',
                      subtitle: '配对后即可像聊天一样互传文件和文字。',
                      action: NeuButton(
                        label: '去配对',
                        tone: NeuButtonTone.primary,
                        onPressed: widget.onOpenDeviceManager,
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    itemCount: peers.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      final peer = peers[index];
                      final selected = peer.deviceId == activePeer?.deviceId;
                      return Semantics(
                        button: true,
                        selected: selected,
                        label:
                            '${peer.deviceName}，${selected ? '当前目标' : '切换为目标设备'}',
                        child: Material(
                          color: selected
                              ? Color.alphaBlend(
                                  neu.accent.withValues(
                                    alpha: neu.isDark ? 0.16 : 0.08,
                                  ),
                                  neu.surface,
                                )
                              : Colors.transparent,
                          shape: RoundedRectangleBorder(
                            borderRadius:
                                const BorderRadius.all(Radius.circular(8)),
                            side: BorderSide(
                              color: selected
                                  ? neu.accent.withValues(alpha: 0.28)
                                  : Colors.transparent,
                            ),
                          ),
                          child: InkWell(
                            onTap: () =>
                                widget.bridge.selectPeer(peer.deviceId),
                            borderRadius:
                                const BorderRadius.all(Radius.circular(8)),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 10,
                              ),
                              child: Row(
                                children: <Widget>[
                                  NeuIconBadge(
                                    icon: peer.osType
                                            .toLowerCase()
                                            .contains('android')
                                        ? Icons.phone_android_rounded
                                        : Icons.desktop_windows_rounded,
                                    color:
                                        selected ? neu.accent : neu.slateMuted,
                                    backgroundColor: selected
                                        ? neu.surface
                                        : neu.insetSurface,
                                    size: 34,
                                    iconSize: 17,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Text(
                                          peer.deviceName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleSmall
                                              ?.copyWith(
                                                fontWeight: selected
                                                    ? FontWeight.w700
                                                    : FontWeight.w500,
                                              ),
                                        ),
                                        const SizedBox(height: 2),
                                        Row(
                                          children: <Widget>[
                                            Container(
                                              width: 6,
                                              height: 6,
                                              decoration: BoxDecoration(
                                                shape: BoxShape.circle,
                                                color: peer.online
                                                    ? neu.healthy
                                                    : neu.controlOutline,
                                              ),
                                            ),
                                            const SizedBox(width: 5),
                                            Expanded(
                                              child: Text(
                                                peer.ip == null
                                                    ? peer.presenceLabel
                                                    : '${peer.presenceLabel} · ${peer.ip}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .labelSmall
                                                    ?.copyWith(
                                                      color: peer.online
                                                          ? neu.healthy
                                                          : neu.textSecondary,
                                                    ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildChatPane(
    BuildContext context, {
    required PairedPeerModel? activePeer,
    required List<_ChatMessage> items,
    required bool isWide,
  }) {
    final neu = NeuTheme.of(context);
    return Column(
      children: <Widget>[
        if (activePeer == null && isWide)
          const Padding(
              padding: EdgeInsets.fromLTRB(24, 24, 24, 8),
              child: NeuPageHeader(title: '传输', subtitle: '向已配对设备发送文件或剪贴板文本。')),
        if (activePeer != null)
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: isWide ? 20 : 14,
              vertical: isWide ? 14 : 10,
            ),
            decoration: BoxDecoration(
              color: neu.surface,
              border: Border(
                bottom: BorderSide(color: neu.hairlineBorder),
              ),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              activePeer.deviceName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          const SizedBox(width: 10),
                          NeuStatusBadge(
                            label: activePeer.presenceLabel,
                            tone: activePeer.online
                                ? NeuStatusTone.healthy
                                : NeuStatusTone.neutral,
                            showDot: true,
                          ),
                        ],
                      ),
                      if (activePeer.ip != null) ...<Widget>[
                        const SizedBox(height: 2),
                        Text(
                          '${activePeer.osType} · ${formatEndpoint(activePeer.ip!, activePeer.port)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ],
                    ],
                  ),
                ),
                if (!isWide) ...<Widget>[
                  NeuButton(
                    size: ControlSize.small,
                    label: '切换收件人',
                    onPressed: () => showNeuDialog<void>(
                      context: context,
                      builder: (ctx) => NeuDialog(
                        title: '选择收件人',
                        subtitle: '仅改变本次传输页的发送目标，不影响备份规则。',
                        actions: <Widget>[
                          NeuButton(
                            label: '取消',
                            onPressed: () => Navigator.pop(ctx),
                          ),
                          if (widget.onOpenDeviceManager != null)
                            NeuButton(
                              label: '管理设备',
                              onPressed: () {
                                Navigator.pop(ctx);
                                widget.onOpenDeviceManager?.call();
                              },
                            ),
                        ],
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final peer
                                in widget.bridge.pairedPeersNotifier.value)
                              WorkspaceObjectRow(
                                title: peer.deviceName,
                                subtitle: peer.ip == null
                                    ? peer.osType
                                    : '${peer.osType} · ${formatEndpoint(peer.ip!, peer.port)}',
                                selected: peer.deviceId == activePeer.deviceId,
                                status: NeuStatusBadge(
                                  label: peer.presenceLabel,
                                  tone: peer.online
                                      ? NeuStatusTone.healthy
                                      : NeuStatusTone.neutral,
                                ),
                                onTap: () {
                                  widget.bridge.selectPeer(peer.deviceId);
                                  Navigator.pop(ctx);
                                },
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                IconButton(
                  tooltip: '刷新记录',
                  constraints: BoxConstraints(
                    minWidth: isWide ? 36 : NeuTokens.minMobileTouchTarget,
                    minHeight: isWide ? 36 : NeuTokens.minMobileTouchTarget,
                  ),
                  icon: AppSvgIcon(
                    AppIconGlyph.refresh,
                    size: 17,
                    color: neu.textSecondary,
                  ),
                  onPressed: () => _refreshHistory(silent: false),
                ),
              ],
            ),
          ),
        if (_loadError != null && items.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: WorkspaceStatusBanner(
              tone: NeuStatusTone.warning,
              message: '刷新记录失败：$_loadError',
              action: NeuButton(
                size: ControlSize.small,
                label: '重试',
                onPressed: () => _refreshHistory(silent: false),
              ),
            ),
          ),
        Expanded(
          child: _loading && items.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(20),
                  child: NeuSkeletonCard(rows: 3),
                )
              : _loadError != null && items.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: NeuEmptyState(
                          icon: Icons.cloud_off_rounded,
                          title: '无法读取传输记录',
                          subtitle: _loadError!,
                          action: NeuButton(
                            label: '重试',
                            glyph: AppIconGlyph.refresh,
                            tone: NeuButtonTone.primary,
                            onPressed: () => _refreshHistory(silent: false),
                          ),
                        ),
                      ),
                    )
                  : items.isEmpty
                  ? Center(
                      child: SingleChildScrollView(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: NeuEmptyState(
                          icon: Icons.chat_bubble_outline_rounded,
                          title: activePeer == null
                              ? '先配对一台设备'
                              : '与 ${activePeer.deviceName} 暂无传输记录',
                          subtitle: activePeer == null
                              ? '配对后即可在这里直接互发文件或文字。'
                              : '点击左下角 + 发送文件，或在输入框输入文字直接发送。',
                          action: activePeer == null
                              ? NeuButton(
                                  label: '去配对设备',
                                  tone: NeuButtonTone.primary,
                                  onPressed: widget.onOpenDeviceManager,
                                )
                              : null,
                        ),
                      ),
                    ))
                  : ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final message = items[index];
                        final item = message.item;
                        final showTime = index == 0 ||
                            (item.createdAtSecs -
                                        items[index - 1].item.createdAtSecs)
                                    .abs() >
                                180;
                        return _MessageBubbleRow(
                          item: item,
                          showTimeHeader: showTime,
                          status: message.status,
                          error: message.error,
                          onRetry: message.retry,
                        );
                      },
                    ),
        ),
        if (activePeer != null)
          if (widget.composerVisible == null)
            _buildInputBar(
              context,
              recipientName: activePeer.deviceName,
              enabled: true,
              peerOffline: !activePeer.online,
            )
          else
            ValueListenableBuilder<bool>(
              valueListenable: widget.composerVisible!,
              builder: (context, visible, _) => visible
                  ? _buildInputBar(
                      context,
                      recipientName: activePeer.deviceName,
                      enabled: true,
                      peerOffline: !activePeer.online,
                    )
                  : const SizedBox.shrink(),
            ),
      ],
    );
  }

  // 底部快速发送区：固定展示目标收件人、离线排队说明、发文件/贴剪贴板快捷入口与桌面快捷键提示；
  // 校验输入法 composing 状态防止中文拼音上屏回车误发，并监听输入内容控制发送按钮主态。
  Widget _buildInputBar(
    BuildContext context, {
    required String recipientName,
    required bool enabled,
    bool peerOffline = false,
  }) {
    final neu = NeuTheme.of(context);
    final platform = Theme.of(context).platform;
    final isDesktopPlatform =
        platform != TargetPlatform.android && platform != TargetPlatform.iOS;
    final isCompactWidth = MediaQuery.sizeOf(context).width < 480;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      decoration: BoxDecoration(
        color: neu.canvas,
        border: Border(
          top: BorderSide(color: neu.hairlineBorder),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(left: 4, right: 4, bottom: 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    peerOffline
                        ? '发送给 $recipientName（对端离线，将入队等待上线自动发送）'
                        : '发送给 $recipientName',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: peerOffline ? neu.warning : neu.textSecondary,
                          fontWeight:
                              peerOffline ? FontWeight.w500 : FontWeight.w400,
                        ),
                  ),
                ),
                if (isDesktopPlatform && MediaQuery.sizeOf(context).width >= 600)
                  Text(
                    'Enter 发送 · Shift+Enter 换行',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
              ],
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              _RoundActionButton(
                glyph: AppIconGlyph.plus,
                tooltip: '发送文件',
                onPressed: enabled ? _pickAndSendFile : null,
              ),
              const SizedBox(width: 8),
              _RoundActionButton(
                icon: Icons.content_paste_rounded,
                tooltip: '粘贴本机剪贴板',
                onPressed: enabled ? _pasteFromClipboard : null,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: AnimatedContainer(
                  duration: NeuMotion.resolvePress(context),
                  constraints:
                      const BoxConstraints(minHeight: 42, maxHeight: 110),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: neu.surface,
                    borderRadius: const BorderRadius.all(Radius.circular(10)),
                    border: Border.all(
                      color: _composerFocused
                          ? neu.accent
                          : neu.hairlineBorder,
                      width: _composerFocused ? 1.4 : 1,
                    ),
                  ),
                  child: Focus(
                    onKeyEvent: (_, event) {
                      final composing = _inputController.value.composing;
                      final isImeComposing =
                          composing.isValid && !composing.isCollapsed;
                      if (!isImeComposing &&
                          event is KeyDownEvent &&
                          (event.logicalKey == LogicalKeyboardKey.enter ||
                              event.logicalKey ==
                                  LogicalKeyboardKey.numpadEnter) &&
                          !HardwareKeyboard.instance.isShiftPressed &&
                          !HardwareKeyboard.instance.isControlPressed &&
                          !HardwareKeyboard.instance.isAltPressed) {
                        if (enabled) {
                          unawaited(_sendText());
                        }
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: TextField(
                      controller: _inputController,
                      focusNode: _composerFocus,
                      enabled: enabled,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => unawaited(_sendText()),
                      decoration: InputDecoration(
                        hintText:
                            isCompactWidth ? '输入文字或链接…' : '输入文字或链接发送…',
                        hintMaxLines: 1,
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding:
                            const EdgeInsets.symmetric(vertical: 11),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _inputController,
                builder: (_, value, __) {
                  final canSend = enabled && value.text.trim().isNotEmpty;
                  return _RoundActionButton(
                    icon: Icons.arrow_upward_rounded,
                    tooltip: '发送',
                    primary: true,
                    onPressed: canSend ? _sendText : null,
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

typedef _PendingChatMessage = ({
  TransferHistoryModel item,
  String? error,
  Future<void> Function()? retry,
});

typedef _ChatMessage = ({
  TransferHistoryModel item,
  String? status,
  String? error,
  Future<void> Function()? retry,
});

class _MessageBubbleRow extends StatelessWidget {
  const _MessageBubbleRow({
    required this.item,
    required this.showTimeHeader,
    this.status,
    this.error,
    this.onRetry,
  });

  final TransferHistoryModel item;
  final bool showTimeHeader;
  final String? status;
  final String? error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final incoming = item.isIncoming;
    final timeStr = item.createdAtSecs > 0
        ? LanVaultBridge.formatRelativeTime('${item.createdAtSecs}')
        : item.formattedTime;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment:
            incoming ? CrossAxisAlignment.start : CrossAxisAlignment.end,
        children: <Widget>[
          if (showTimeHeader && timeStr.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 10),
              child: Center(
                child: Text(
                  timeStr,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: neu.textSecondary,
                      ),
                ),
              ),
            ),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: (MediaQuery.sizeOf(context).width * 0.76)
                  .clamp(220.0, 420.0),
            ),
            child: item.isFile
                ? _buildFileBubble(context, incoming)
                : _buildTextBubble(context, incoming),
          ),
          if (status != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text(
                    error != null && error!.isNotEmpty
                        ? '$status · $error'
                        : status!,
                    semanticsLabel: error == null ? status : '$status：$error',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: status!.contains('失败')
                              ? neu.danger
                              : (status!.contains('未确认')
                                  ? neu.warning
                                  : neu.textSecondary),
                          fontWeight: status!.contains('失败')
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                  ),
                  if (onRetry != null)
                    NeuButton(
                      size: ControlSize.small,
                      label: '重试',
                      glyph: AppIconGlyph.refresh,
                      onPressed: onRetry,
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFileBubble(BuildContext context, bool incoming) {
    final neu = NeuTheme.of(context);
    final visual = _fileVisual(item.title, neu);
    const prefix = '已保存至 ';
    final path = incoming && item.subtitle.startsWith(prefix)
        ? item.subtitle.substring(prefix.length)
        : '';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: neu.surface,
        borderRadius: const BorderRadius.all(Radius.circular(11)),
        border: Border.all(color: neu.hairlineBorder),
        boxShadow: neu.controlShadows,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          NeuIconBadge(
            icon: visual.icon,
            color: visual.color,
            backgroundColor: visual.background,
            size: 40,
            iconSize: 20,
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 3),
                Text(
                  item.sizeBytes > 0
                      ? SystemEnvHelper.formatBytes(item.sizeBytes)
                      : (incoming ? '已接收文件' : '已发送文件'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: neu.textSecondary,
                      ),
                ),
                if (path.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  NeuButton(
                    size: ControlSize.small,
                    icon: Icons.copy_rounded,
                    label: '复制保存路径',
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: path));
                      if (context.mounted) NeuToast.success(context, '已复制文件路径');
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTextBubble(BuildContext context, bool incoming) {
    final text = (item.content != null && item.content!.isNotEmpty)
        ? item.content!
        : item.title;
    return _HoverCopyBubble(text: text, incoming: incoming);
  }
}

/// 文本气泡：桌面端悬停浮现复制按钮，移动端保持常驻复制入口。
class _HoverCopyBubble extends StatefulWidget {
  const _HoverCopyBubble({required this.text, required this.incoming});

  final String text;
  final bool incoming;

  @override
  State<_HoverCopyBubble> createState() => _HoverCopyBubbleState();
}

class _HoverCopyBubbleState extends State<_HoverCopyBubble> {
  bool _hovered = false;
  bool _copyFocused = false;

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final isDesktop =
        MediaQuery.sizeOf(context).width >= NeuTokens.breakpointWide;
    final reduced = NeuMotion.isReduced(context);
    final duration = reduced ? Duration.zero : NeuMotion.resolveState(context);
    final showCopy = !isDesktop || _hovered || _copyFocused;

    final bubble = Material(
      color: widget.incoming ? neu.surface : neu.accent,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(11)),
        side: widget.incoming
            ? BorderSide(color: neu.hairlineBorder)
            : BorderSide.none,
      ),
      elevation: 0,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.all(Radius.circular(11)),
          boxShadow: neu.controlShadows,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            Flexible(
              child: SelectableText(
                widget.text,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: widget.incoming ? neu.textPrimary : neu.onAccent,
                      height: 1.4,
                    ),
              ),
            ),
            const SizedBox(width: 6),
            AnimatedSlide(
              offset:
                  !reduced && !showCopy ? const Offset(0.18, 0) : Offset.zero,
              duration: duration,
              curve: NeuMotion.resolveStateCurve(context),
              child: AnimatedOpacity(
                opacity: showCopy ? 1 : 0,
                duration: duration,
                curve: NeuMotion.resolveStateCurve(context),
                child: Semantics(
                  button: true,
                  label: '复制消息',
                  child: Tooltip(
                    message: '复制消息',
                    child: InkWell(
                      borderRadius: const BorderRadius.all(Radius.circular(8)),
                      onFocusChange: (focused) =>
                          setState(() => _copyFocused = focused),
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: widget.text));
                        NeuToast.success(context, '已复制到剪贴板');
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: Icon(
                          Icons.copy_rounded,
                          size: 14,
                          color:
                              widget.incoming ? neu.textSecondary : neu.onAccent,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (!isDesktop) return bubble;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: bubble,
    );
  }
}

({IconData icon, Color color, Color background}) _fileVisual(
  String title,
  NeuTheme neu,
) {
  final normalized = title.replaceAll('\\', '/');
  final name = normalized.split('/').last;
  final dot = name.lastIndexOf('.');
  final ext = dot >= 0 ? name.substring(dot + 1).toLowerCase() : '';

  if (const <String>{
    'jpg',
    'jpeg',
    'png',
    'gif',
    'webp',
    'bmp',
    'svg',
    'heic',
  }.contains(ext)) {
    return (
      icon: Icons.image_rounded,
      color: neu.accent,
      background: neu.accentSoft,
    );
  }
  if (const <String>{
    'mp4',
    'mov',
    'mkv',
    'avi',
    'webm',
  }.contains(ext)) {
    return (
      icon: Icons.movie_rounded,
      color: neu.healthyAlt,
      background: neu.healthySoft,
    );
  }
  if (const <String>{
    'mp3',
    'wav',
    'flac',
    'aac',
    'ogg',
    'm4a',
  }.contains(ext)) {
    return (
      icon: Icons.audiotrack_rounded,
      color: neu.healthyAlt,
      background: neu.healthySoft,
    );
  }
  if (const <String>{
    'pdf',
    'doc',
    'docx',
    'txt',
    'md',
    'rtf',
    'xls',
    'xlsx',
    'ppt',
    'pptx',
    'csv',
  }.contains(ext)) {
    return (
      icon: Icons.description_rounded,
      color: neu.warning,
      background: neu.folderGoldSoft,
    );
  }
  if (const <String>{
    'zip',
    'rar',
    '7z',
    'tar',
    'gz',
    'bz2',
    'xz',
  }.contains(ext)) {
    return (
      icon: Icons.folder_zip_rounded,
      color: neu.chartIndigo,
      background: neu.chartIndigoSoft,
    );
  }
  return (
    icon: Icons.insert_drive_file_rounded,
    color: neu.textSecondary,
    background: neu.insetSurface,
  );
}

class _RoundActionButton extends StatefulWidget {
  const _RoundActionButton({
    this.icon,
    this.glyph,
    required this.tooltip,
    required this.onPressed,
    this.primary = false,
  }) : assert(icon != null || glyph != null, 'Provide icon or glyph.');

  final IconData? icon;
  final AppIconGlyph? glyph;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool primary;

  @override
  State<_RoundActionButton> createState() => _RoundActionButtonState();
}

class _RoundActionButtonState extends State<_RoundActionButton> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final enabled = widget.onPressed != null;
    final fg = widget.primary
        ? neu.onAccent
        : (enabled
            ? neu.textPrimary
            : neu.textSecondary.withValues(alpha: 0.45));
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.tooltip,
      child: Tooltip(
        message: widget.tooltip,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: Material(
              color: widget.primary
                  ? (enabled
                      ? neu.accent
                      : neu.accent.withValues(alpha: 0.35))
                  : (_hovered && enabled ? neu.hoverSurface : neu.surface),
              shape: CircleBorder(
                side: BorderSide(
                  color: _focused && enabled
                      ? neu.accent
                      : (widget.primary
                          ? Colors.transparent
                          : (_hovered && enabled
                              ? neu.controlOutline
                              : neu.hairlineBorder)),
                ),
              ),
              child: InkWell(
                onTap: widget.onPressed,
                onHover: (v) => setState(() => _hovered = v),
                onFocusChange: (v) => setState(() => _focused = v),
                customBorder: const CircleBorder(),
                child: SizedBox(
                  width: 42,
                  height: 42,
                  child: Center(
                    child: widget.glyph != null
                        ? AppSvgIcon(widget.glyph!, size: 19, color: fg)
                        : Icon(widget.icon, size: 20, color: fg),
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
