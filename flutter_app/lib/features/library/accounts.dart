part of 'library_screen.dart';

extension _Accounts on _LibraryScreenState {
  Json get members =>
      lib.prefs.putIfAbsent('members', () => <String, dynamic>{});
  Future<void> addMember() async {
    final role = await choose('选择家庭视图', ['家庭成员', '长辈', '儿童'],
        note: '长辈使用大字号。儿童仅显示本次明确选中的图片和影音。');
    if (role == null) return;
    final input = await form(
        '创建家庭账号', {'账号': '$role${members.length + 1}', '密码（至少 8 位）': ''},
        note: '成员只能登录专属链接，逐次授权文件。账号保存在本机，密码以加盐摘要保存。');
    if (input == null) return;
    final name = input.first.trim();
    if (name.isEmpty || members.containsKey(name) || input.last.length < 8) {
      throw const FormatException('账号重复、为空或密码太短');
    }
    final salt = token();
    members[name] = {
      'salt': salt,
      'hash': await memberHash(input.last, salt),
      'role': role
    };
    lib.record('新增家庭账号 · $name');
    await lib.save();
  }

  Future<void> permissions(String name) async {
    final links =
        lib.portal.grants.values.where((g) => g.account == name).toList();
    final menu = await choose(name, ['授权文件夹', '授权投递目录', '撤销账号'],
        note: links.isEmpty
            ? '没有生效中的授权'
            : links.map((g) => '${g.name} · ${g.items.length} 项').join('\n'));
    if (menu == null) return;
    if (menu == '撤销账号') {
      if (!await confirm('撤销 $name？', '所有关联链接和会话将失效。已下载文件仍在对方设备中。', danger: true)) return;
      for (final g in links) {
        lib.portal.revoke(g);
      }
      members.remove(name);
      lib.prefs.remove('resume:$name');
      lib.record('撤销账号 · $name');
      await lib.save();
      return;
    }
    final dir = await bridge.pickDirectory(description: menu);
    if (dir == null) return;
    final folder = Directory(await Directory(dir).resolveSymbolicLinks());
    if (p.isWithin(folder.path, lib.home!.path) ||
        p.equals(folder.path, lib.home!.path)) {
      throw const FormatException('请选择具体资料目录');
    }
    if (menu == '授权投递目录') {
      await issue([], account: name, inbox: folder);
    } else {
      await issue(await scan(folder.path), account: name);
    }
  }

  Future<void> issue(List<Entry> selection,
      {String account = '', Directory? inbox, bool api = false}) async {
    final member = members[account];
    if (!api && member == null) throw StateError('账号已撤销');
    final profile = member?['role'] ?? '';
    final entries = selection
        .where(
            (e) => profile != '儿童' || {'图片', '音乐', '视频'}.contains(e.category))
        .toList();
    if (entries.isEmpty && inbox == null) throw StateError('没有可授权的内容');
    final info = await form(
        api ? '只读 API 授权' : '授权给 $account', {'有效小时数': api ? '1' : '24'},
        note: inbox != null
            ? '只能投递至 ${inbox.path}，无法读取已有文件。'
            : '${entries.length} 个文件，当前清单固定。\n${entries.take(6).map((e) => e.name).join("\n")}\n${api ? "持有令牌者可读取所选文件。" : "已授权内容可被保存到对方设备。"}',
        ok: '授权');
    if (info == null) return;
    final hours = int.tryParse(info.first) ?? 0;
    if (hours < 1 || hours > 720) throw const FormatException('有效期 1 至 720 小时');
    final resolved = <Entry>[];
    for (final e in entries) {
      resolved.add(await lib.materialize(e));
    }
    final grant = Grant(api ? '只读资料 API' : '$account 的空间', resolved,
        DateTime.now().add(Duration(hours: hours)), 50,
        account: account,
        profile: profile,
        salt: member?['salt'] ?? '',
        password: member?['hash'] ?? '',
        inbox: inbox,
        api: api,
        canRequest: profile == '家庭成员' && inbox == null,
        progress: api
            ? null
            : lib.prefs
                .putIfAbsent('resume:$account', () => <String, dynamic>{}));
    await lib.portal.open(grant);
    lib.record('授权 ${grant.name} · ${entries.length} 项');
    await lib.save();
    await showLink(grant);
  }
}
