part of 'pairing_screen.dart';

class _PeerFolders extends StatefulWidget {
  const _PeerFolders({required this.bridge, required this.peer});
  final LanVaultBridge bridge;
  final PairedPeerModel peer;
  @override
  State<_PeerFolders> createState() => _PeerFoldersState();
}

class _PeerFoldersState extends State<_PeerFolders> {
  Map<String, dynamic> model = {};
  String? error;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    _run('status');
  }

  Future<void> _run(String action,
      [Map<String, Object?> options = const {}]) async {
    if (busy || !mounted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final next = await widget.bridge
          .networkAction(widget.peer.deviceId, action, options);
      if (mounted) setState(() => model = next);
    } catch (e) {
      if (mounted) setState(() => error = LanVaultBridge.formatUserError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> _confirm(String title, String body) async {
    return await showNeuDialog<bool>(
            context: context,
            builder: (ctx) => NeuDialog(
                title: title,
                actions: [
                  NeuButton(
                      label: '取消', onPressed: () => Navigator.pop(ctx, false)),
                  NeuButton(
                      label: '确认',
                      tone: NeuButtonTone.primary,
                      onPressed: () => Navigator.pop(ctx, true)),
                ],
                child: Text(body))) ??
        false;
  }

  Future<void> _select(String action) async {
    final dir = await widget.bridge.pickDirectory(description: '选择独立的双向目录');
    if (!mounted || dir == null) return;
    final grant = action == 'grant';
    final detail = grant
        ? '允许对端列出、读取、新增和更新此目录中的文件。新授权会替换旧授权。'
        : '将与对方已授权目录立即对账，应用运行时每分钟检查一次。';
    final name = widget.peer.deviceName;
    if (await _confirm(grant ? '授权给 $name？' : '建立双向同步？',
        '$dir\n\n$detail 删除不会传播，单侧缺失的文件会从另一端补回。双方同时修改时保留两份原件。请选择专用目录。')) {
      await _run(action, {'path': dir});
    }
  }

  Future<void> _route(bool relay) async {
    final address =
        TextEditingController(text: relay ? '' : widget.peer.ip ?? '');
    final port = TextEditingController(
        text: relay ? '17842' : (widget.peer.port ?? 7842).toString());
    final accepted = await showNeuDialog<bool>(
        context: context,
        builder: (ctx) => NeuDialog(
            title: relay ? '验证自建中继' : '验证备用直连',
            subtitle: '地址只在通过已配对设备的身份校验后保存。',
            actions: [
              NeuButton(
                  label: '取消', onPressed: () => Navigator.pop(ctx, false)),
              NeuButton(
                  label: '验证并保存',
                  tone: NeuButtonTone.primary,
                  onPressed: () => Navigator.pop(ctx, true)),
            ],
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              NeuInsetField(
                  controller: address,
                  label: '地址或域名',
                  hint: 'IPv4、IPv6 或域名',
                  prefixIcon: Icons.public),
              const SizedBox(height: 12),
              NeuInsetField(
                  controller: port,
                  label: relay ? '中继客户端端口' : '服务端口',
                  hint: '端口号',
                  prefixIcon: Icons.numbers),
            ])));
    final values = {
      'host': address.text.trim(),
      'port': int.tryParse(port.text.trim()),
      'relay': relay
    };
    address.dispose();
    port.dispose();
    if (accepted == true) await _run('add_route', values);
  }

  @override
  Widget build(BuildContext context) {
    final type = Theme.of(context).textTheme;
    final current = model['current'];
    final routes = model['routes'] as List? ?? [];
    final canGrant = model['can_grant'] == true;
    final linked = model['folder'] != null;
    Widget button(String label, VoidCallback run,
            {bool red = false, bool primary = false}) =>
        NeuButton(
            label: label,
            size: ControlSize.small,
            tone: red
                ? NeuButtonTone.danger
                : primary
                    ? NeuButtonTone.primary
                    : NeuButtonTone.neutral,
            onPressed: busy ? null : run);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (busy)
        const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: LinearProgressIndicator()),
      if (error != null)
        Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SelectableText(error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error))),
      Row(children: [
        Expanded(child: Text('自动选路', style: type.titleMedium)),
        button('刷新', () => _run('status'))
      ]),
      const SizedBox(height: 8),
      Text(
          current == null
              ? '从本机向对端发起配对后即可管理备用地址。'
              : '启用自动重连后，直连断开会尝试已验证的备用地址。使用中继期间会定时尝试恢复直连。',
          style: type.bodySmall),
      for (final route in routes)
        Padding(
            padding: const EdgeInsets.only(top: 10),
            child: NeuCard(
                inset: true,
                padding: const EdgeInsets.all(12),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          (route['relay'] == true ? '自建中继' : '直连') +
                              (route['origin'] == current ? ' · 当前路径' : ''),
                          style: type.labelMedium),
                      SelectableText(route['origin'].toString(),
                          style: type.bodySmall),
                      if (route['origin'] != current)
                        TextButton(
                            onPressed: busy
                                ? null
                                : () => _run('remove_route',
                                    {'origin': route['origin']}),
                            child: const Text('移除备用地址')),
                    ]))),
      if (current != null) ...[
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          button('添加直连', () => _route(false)),
          button('添加中继', () => _route(true))
        ]),
      ],
      const SizedBox(height: 18),
      const Divider(),
      const SizedBox(height: 12),
      Text('双向目录', style: type.titleMedium),
      const SizedBox(height: 8),
      Text('先在接收配对的一端授权独立目录，再在另一端选择要同步的本机目录。文件更新会保留历史副本，无需输入对端路径。',
          style: type.bodySmall),
      if (canGrant) ...[
        const SizedBox(height: 14),
        Text('允许对端同步的目录', style: type.labelLarge),
        if (model['grant'] != null) SelectableText(model['grant'].toString()),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          button(model['grant'] == null ? '授权本机目录' : '更换目录',
              () => _select('grant'),
              primary: model['grant'] == null),
          if (model['grant'] != null)
            button('收回授权', () async {
              if (await _confirm('收回授权？', '停止对端的后续访问，保留已同步的文件。')) {
                await _run('revoke');
              }
            }, red: true)
        ])
      ],
      if (current != null) ...[
        const SizedBox(height: 16),
        Text('此设备上的同步位置', style: type.labelLarge),
        if (linked) ...[
          SelectableText(model['folder'].toString()),
          Text(model['status']?.toString() ?? '', style: type.bodySmall)
        ],
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (!linked) button('连接已授权目录', () => _select('link'), primary: true),
          if (linked) button('立即同步', () => _run('sync'), primary: true),
          if (linked)
            button('停止同步', () async {
              if (await _confirm('停止同步？', '停止此任务，保留两端已有文件。')) {
                await _run('unlink');
              }
            }, red: true),
        ]),
      ],
      if (!canGrant && current == null && !busy)
        const Text('请在本机开启存储服务，并让对端发起配对。'),
    ]);
  }
}
