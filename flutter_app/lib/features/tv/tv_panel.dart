import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../library/files.dart';
import '../library/portal.dart';
import '../library/workspace.dart';
import '../library/qr_widget.dart';
import 'receivers.dart';
import 'tv_controller.dart';

class TvPanel extends StatefulWidget {
  const TvPanel(
      {super.key, required this.library, required this.onAdd, this.selection});
  final Library library;
  final VoidCallback onAdd;
  final List<Entry>? selection;
  @override
  State<TvPanel> createState() => _TvPanelState();
}

class _TvPanelState extends State<TvPanel> {
  TvController get c => widget.library.television;
  List<String> addresses = [];
  String? address;
  String scope = '';
  double? seek, level;
  @override
  void initState() {
    super.initState();
    unawaited(_network());
  }

  Future<void> _network() async {
    try {
      final ips = await lanAddresses();
      final priority = widget.library.bridge.pairedPeersNotifier.value
          .where((p) => p.online)
          .map((p) => p.ip ?? '')
          .toList();
      int score(String ip) => priority.any(
              (p) => p.startsWith(ip.substring(0, ip.lastIndexOf('.') + 1)))
          ? 0
          : ip.startsWith('192.168.')
              ? 1
              : 2;
      if (!mounted) return;
      setState(() {
        addresses = ips.map((v) => v.address).toList()
          ..sort((a, b) => score(a).compareTo(score(b)));
        address = c.host?.address ?? addresses.firstOrNull;
      });
    } catch (_) {
      if (mounted) setState(() => addresses = []);
    }
  }

  Widget btn(String text, IconData icon, Future<void> Function() fn,
      {bool main = false}) {
    void call() => unawaited(c.run(fn));
    return main
        ? FilledButton.icon(
            onPressed: c.busy ? null : call,
            icon: Icon(icon, size: 18),
            label: Text(text))
        : OutlinedButton.icon(
            onPressed: c.busy ? null : call,
            icon: Icon(icon, size: 18),
            label: Text(text));
  }

  Widget group(List<Widget> list) => Wrap(
      spacing: 10,
      runSpacing: 9,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: list);
  Widget panel(String label, List<Widget> content) {
    final theme = Theme.of(context);
    return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: theme.dividerColor.withValues(alpha: .2)),
            color: theme.colorScheme.surface),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label,
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          ...content
        ]));
  }

  String duration(double value) =>
      Duration(seconds: value.round()).toString().split('.').first;
  Future<void> send(Receiver r) async {
    final yes = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
                title: Text('投至 ${r.name}？'),
                content: Text(
                    '${r.label} · ${r.ip}\n只为此地址打开当前影片的临时播放链接，局域网媒体流使用 HTTP。请确认是你信任的设备。'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(d),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(d, true),
                      child: const Text('开始播放'))
                ]));
    if (yes == true && mounted) await c.choose(r);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final s = c.server;
        final items = (widget.selection ?? widget.library.files)
            .where((v) =>
                !v.remote && (videos.contains(v.ext) || sounds.contains(v.ext)))
            .toList();
        final roots = items.map((e) => e.root).toSet();
        if (!roots.contains(scope)) scope = '';
        final list =
            items.where((v) => scope.isEmpty || scope == v.root).toList();
        final indexes = [
          if (s != null)
            for (final (i, e) in s.items.indexed)
              if (videos.contains(e.ext) || sounds.contains(e.ext)) i
        ];
        final current = c.web?.state;
        final total = (current?['duration'] ?? 0).toDouble() as double;
        final pos = (current?['position'] ?? 0).toDouble() as double;
        final theme = Theme.of(context);
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                  padding: const EdgeInsets.all(22),
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      gradient: const LinearGradient(
                          colors: [Color(0xff152535), Color(0xff164942)])),
                  child: DefaultTextStyle(
                      style: const TextStyle(
                          color: Color(0xffd6e7e3), fontSize: 14, height: 1.65),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Row(children: [
                              Icon(Icons.cast_connected_rounded,
                                  color: Color(0xff9ff2cd)),
                              SizedBox(width: 10),
                              Flexible(
                                  child: Text('EveryoneNAS  /  TV',
                                      style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xff9ff2cd))))
                            ]),
                            const SizedBox(height: 12),
                            Text(s == null ? '让电视成为第二块屏幕' : '在电视浏览器打开',
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 22,
                                    color: Colors.white)),
                            if (s == null)
                              const Text(
                                  '同一局域网内无需安装电视应用。也可以直接连接 DLNA 和 Google Cast 接收器。')
                            else ...[
                              SelectableText(s.url,
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 22,
                                      fontWeight: FontWeight.w600)),
                              const Text('核对电视上的六位号码，在下方允许连接。关闭服务会立即撤销播放链接。'),
                              const SizedBox(height: 12),
                              group([
                                FilledButton.tonalIcon(
                                    onPressed: () async {
                                      await Clipboard.setData(
                                          ClipboardData(text: s.url));
                                      if (mounted) {
                                        c.status = '已复制电视网址';
                                        c.refresh();
                                      }
                                    },
                                    icon: const Icon(Icons.copy),
                                    label: const Text('复制网址')),
                                FilledButton.tonal(
                                    onPressed: () => showDialog<void>(
                                        context: context,
                                        builder: (d) => AlertDialog(
                                                title: const Text('手机或平板扫码观看'),
                                                content: LocalQr(s.url),
                                                actions: [
                                                  TextButton(
                                                      onPressed: () =>
                                                          Navigator.pop(d),
                                                      child: const Text('关闭'))
                                                ])),
                                    child: const Text('二维码')),
                                FilledButton.tonal(
                                    onPressed: () => c.run(c.close),
                                    child: const Text('关闭服务'))
                              ])
                            ]
                          ]))),
              if (c.busy) const LinearProgressIndicator(),
              if (c.status != null)
                Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: SelectableText(c.status!)),
              if (s == null)
                panel('选择本次开放的媒体', [
                  if (roots.isNotEmpty)
                    DropdownButton<String>(
                        value: scope,
                        isExpanded: true,
                        items: [
                          DropdownMenuItem(
                              value: '',
                              child: Text('全部已选来源 · ${items.length} 项')),
                          for (final r in roots)
                            DropdownMenuItem(
                                value: r,
                                child: Text(r,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis))
                        ],
                        onChanged: (v) => setState(() => scope = v ?? '')),
                  if (addresses.length > 1)
                    DropdownButton<String>(
                        value: addresses.contains(address)
                            ? address
                            : addresses.first,
                        isExpanded: true,
                        items: [
                          for (final ip in addresses)
                            DropdownMenuItem(
                                value: ip, child: Text('本机地址 · $ip'))
                        ],
                        onChanged: (v) => setState(() => address = v)),
                  const SizedBox(height: 10),
                  Text(list.isEmpty
                      ? '收录含视频或音频的本机文件夹，或先从备份中取回媒体。'
                      : '仅开放 ${list.length} 个音视频及同目录匹配的字幕。电视端使用局域网 HTTP，请仅在可信网络启用。也可以在影音页勾选单独影片后投屏。'),
                  const SizedBox(height: 14),
                  group([
                    if (list.isNotEmpty)
                      btn('开启电视端', Icons.play_arrow_rounded, () async {
                        final companions = widget.library.files.where((t) =>
                            !t.remote &&
                            {'vtt', 'srt'}.contains(t.ext) &&
                            list.any((e) => subtitleLanguage(e, t) != null));
                        await c
                            .start([...list, ...companions], address: address);
                      }, main: true),
                    OutlinedButton.icon(
                        onPressed: widget.onAdd,
                        icon: const Icon(Icons.folder_open),
                        label: const Text('收录文件夹'))
                  ])
                ])
              else ...[
                if (s.sessions.values.any((g) => !g.approved))
                  panel('等待你确认', [
                    for (final g
                        in s.sessions.values.where((v) => !v.approved)) ...[
                      Text('${g.name}  ·  ${g.address}'),
                      Text(g.code,
                          style: theme.textTheme.headlineMedium
                              ?.copyWith(letterSpacing: 6)),
                      group([
                        btn('号码一致，允许连接', Icons.check, () => c.selectWeb(g),
                            main: true),
                        btn('拒绝', Icons.close, () async => s.revoke(g))
                      ])
                    ]
                  ]),
                panel('播放与控制', [
                  DropdownButton<int>(
                      value: c.selected,
                      isExpanded: true,
                      items: [
                        for (final i in indexes)
                          DropdownMenuItem(
                              value: i,
                              child: Text(s.items[i].title,
                                  overflow: TextOverflow.ellipsis))
                      ],
                      onChanged: (i) {
                        if (i != null) {
                          c.selected = i;
                          c.refresh();
                        }
                      }),
                  group([
                    DropdownButton<String>(
                        value: c.quality,
                        items: [
                          for (final q in [
                            'auto',
                            'direct',
                            '480',
                            '720',
                            '1080',
                            '2160'
                          ])
                            DropdownMenuItem(
                                value: q,
                                child: Text(q == 'auto'
                                    ? '自动'
                                    : q == 'direct'
                                        ? '原片直放'
                                        : '${q}p'))
                        ],
                        onChanged: (q) {
                          if (q != null) {
                            c.quality = q;
                            c.refresh();
                          }
                        }),
                    Text(
                        '${s.transcode.encoder ?? "检测编码器中"} · 已转码 ${s.transcode.segments} 段')
                  ]),
                  if (s.transcode.diagnostic != null)
                    Text(s.transcode.diagnostic!),
                  if (c.ready) ...[
                    Text('当前接收器 · ${c.target?.name ?? c.web?.address}'),
                    if (current != null && current['index'] != null)
                      Text(
                          '${current['playing'] == true ? "播放中" : "已暂停"} · ${s.items[current["index"]].title}'),
                    const SizedBox(height: 10),
                    group([
                      btn('播放所选', Icons.cast, () => c.play(c.selected!),
                          main: true),
                      for (final (op, name, icon) in [
                        ('prev', '上一项', Icons.skip_previous),
                        ('play', '播放', Icons.play_arrow),
                        ('pause', '暂停', Icons.pause),
                        ('next', '下一项', Icons.skip_next),
                        ('stop', '停止', Icons.stop)
                      ])
                        IconButton(
                            onPressed: c.busy
                                ? null
                                : () => c.run(() => c.control(op)),
                            tooltip: name,
                            icon: Icon(icon))
                    ]),
                    if (total > 0) ...[
                      Text('${duration(seek ?? pos)} / ${duration(total)}'),
                      Slider(
                          value: (seek ?? pos).clamp(0, total),
                          max: total,
                          onChanged: (v) => setState(() => seek = v),
                          onChangeEnd: (v) {
                            seek = null;
                            c.run(() => c.control('seek', v));
                          })
                    ],
                    if (c.target != null)
                      btn('跳转时间', Icons.timelapse, () async {
                        final seconds = await showDialog<int>(
                            context: context,
                            builder: (d) => SimpleDialog(
                                    title: const Text('选择起点'),
                                    children: [
                                      for (final t in [
                                        0,
                                        30,
                                        60,
                                        120,
                                        300,
                                        600,
                                        900,
                                        1800
                                      ])
                                        SimpleDialogOption(
                                            onPressed: () =>
                                                Navigator.pop(d, t),
                                            child: Text(duration(t.toDouble())))
                                    ]));
                        if (seconds != null) {
                          await c.control('seek', seconds.toDouble());
                        }
                      }),
                    Row(children: [
                      const Icon(Icons.volume_up_outlined),
                      Expanded(
                          child: Slider(
                              value: level ?? c.volume,
                              onChanged: (v) => setState(() => level = v),
                              onChangeEnd: (v) {
                                level = null;
                                c.run(() => c.control('volume', v));
                              }))
                    ])
                  ] else
                    const Text('等待浏览器配对或选择下方发现的电视。')
                ]),
                panel('接收设备', [
                  for (final g in s.sessions.values.where((v) => v.approved))
                    ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.tv),
                        title: Text(g.name),
                        subtitle: Text(g.address),
                        selected: g == c.web,
                        onTap: () => c.run(() => c.selectWeb(g)),
                        trailing: IconButton(
                            tooltip: '断开',
                            onPressed: () => s.revoke(g),
                            icon: const Icon(Icons.close))),
                  btn('搜索 DLNA / Google Cast', Icons.wifi_tethering, c.search),
                  for (final d in c.devices)
                    ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(d.name),
                        subtitle: Text('${d.label} · ${d.ip}'),
                        onTap: () => c.run(() => send(d)))
                ])
              ]
            ]);
      });
}
