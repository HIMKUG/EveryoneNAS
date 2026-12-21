import 'dart:io';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../library/files.dart';
import '../library/workspace.dart';
import 'plugin_host.dart';

class PluginPanel extends StatefulWidget {
  const PluginPanel({super.key, required this.library, this.entries});
  final Library library;
  final List<Entry>? entries;
  @override
  State<PluginPanel> createState() => _Panel();
}

class _Panel extends State<PluginPanel> {
  Library get lib => widget.library;
  String? note;
  Future<void> add() async {
    try {
      final path = await lib.bridge.pickFile(title: '选择插件 manifest.json');
      if (path == null) return;
      final f = File(path);
      if (await f.length() > 16384) throw const FormatException('清单过大');
      final m = PluginManifest.parse(await f.readAsString());
      final entries = widget.entries ?? [];
      if (entries.isEmpty) {
        final file = await lib.bridge.pickFile(title: '选择一个允许插件访问的文件');
        if (file == null) return;
        entries.add(await localEntry(file));
      }
      if (!mounted) return;
      final yes = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
                  title: Text('授权 ${m.name}？'),
                  content: SingleChildScrollView(
                      child: Text([
                    '${m.id}  ·  ${m.version}',
                    '仅限以下 ${entries.length} 个文件，有效期 1 小时。',
                    ...entries.take(6).map((e) => e.title),
                    '',
                    ...m.permissions.map((k) => '• ${capabilities[k]}'),
                    '',
                    '插件名称由清单声明。持有凭据的本机程序可使用上述权限，请仅交给信任的开发者。'
                  ].join('\n'))),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(c),
                        child: const Text('取消')),
                    FilledButton(
                        onPressed: () => Navigator.pop(c, true),
                        child: const Text('允许本次访问'))
                  ]));
      if (yes != true || !mounted) return;
      await lib.plugins.authorize(m, entries);
      lib.record('插件授权 · ${m.id} · ${entries.length} 项');
      await lib.save();
    } catch (e) {
      if (mounted) setState(() => note = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: lib.plugins,
      builder: (context, _) =>
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('开发者接口  /  v1', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            const Text(
                '导入 JSON 清单后，应用在本机开启临时接口。插件独立运行，只能访问你选中的文件。标签建议需要确认，不自动运行第三方程序。'),
            const SizedBox(height: 18),
            OutlinedButton.icon(
                onPressed: add,
                icon: const Icon(Icons.extension_outlined),
                label: const Text('导入插件清单')),
            if (note != null) Text(note!),
            for (final g in lib.plugins.active)
              Card(
                  child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(g.plugin.name,
                                style: Theme.of(context).textTheme.titleMedium),
                            Text(
                                '${g.entries.length} 项 · ${g.expires.toString().substring(0, 16)} 到期'),
                            Text(g.plugin.permissions.join(' · ')),
                            Wrap(children: [
                              TextButton(
                                  onPressed: () async {
                                    await Clipboard.setData(ClipboardData(
                                        text: jsonEncode({
                                      'endpoint': lib.plugins.endpoint,
                                      'token': g.secret
                                    })));
                                    if (mounted) {
                                      setState(
                                          () => note = '临时凭据已复制，使用后请清空剪贴板。');
                                    }
                                  },
                                  child: const Text('复制临时凭据')),
                              TextButton(
                                  onPressed: () {
                                    lib.plugins.revoke(g);
                                    setState(() => note = '本次授权已撤销');
                                  },
                                  child: const Text('撤销'))
                            ]),
                            for (final p in g.suggestions)
                              ListTile(
                                  title: Text(p.entry.title),
                                  subtitle: Text(p.tags),
                                  trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                            tooltip: '拒绝',
                                            icon: const Icon(Icons.close),
                                            onPressed: () => setState(
                                                () => g.suggestions.remove(p))),
                                        IconButton(
                                            tooltip: '添加标签',
                                            icon: const Icon(Icons.check),
                                            onPressed: () async {
                                              try {
                                                await p.entry.checked();
                                                if (!mounted ||
                                                    !g.valid ||
                                                    !g.suggestions
                                                        .contains(p)) {
                                                  return;
                                                }
                                                final meta =
                                                    lib.details(p.entry);
                                                meta['tags'] =
                                                    '${meta["tags"] ?? ""} ${p.tags}'
                                                        .trim();
                                                g.suggestions.remove(p);
                                                await lib.save();
                                                if (mounted) setState(() {});
                                              } catch (e) {
                                                if (mounted) {
                                                  setState(() =>
                                                      note = e.toString());
                                                }
                                              }
                                            })
                                      ]))
                          ])))
          ]));
}
