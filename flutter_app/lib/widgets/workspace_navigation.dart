part of '../main.dart';

// 导航目录、顶部搜索命令面板与桌面通顶侧栏。
// 设计依据：
// 1. 分组提示（互联/数据/设置）小、细（Normal 350）、弱色且不进入 Tab 顺序；
// 2. 栏目入口（总览/设备/传输/远程桌面/存储/备份/历史版本）使用统一 17px 线性 SVG +
//    15/22 真实 Bold 700 中文名，形成「组名 x≈24 -> SVG x≈26 -> 栏目名 x≈51」的刻意阶梯；
// 3. 搜索命令面板统一展示顺序与回车执行项（修复旧版设备排在前却回车跳转首功能的错位），
//    并明确区分“查看设备详情”与“发给此设备”。

class _Destination {
  const _Destination(
    this.tab,
    this.index,
    this.label,
    this.icon,
    this.glyph,
    this.group, [
    this.keywords = '',
    this.query = '',
  ]);
  final _ShellTab tab;
  final int index;
  final String label;
  final IconData icon;
  final AppIconGlyph glyph;
  final String group;
  final String keywords;
  final String query;
}

const _destinations = [
  _Destination(
    _ShellTab.dashboard,
    0,
    '总览',
    Icons.home_outlined,
    AppIconGlyph.overview,
    '',
    '工作台 首页',
  ),
  _Destination(
    _ShellTab.devices,
    0,
    '设备',
    Icons.devices_outlined,
    AppIconGlyph.devices,
    '互联',
    '配对 连接地址 指纹 PIN 添加设备',
  ),
  _Destination(
    _ShellTab.transfer,
    0,
    '传输',
    Icons.swap_horiz_rounded,
    AppIconGlyph.transfer,
    '互联',
    '快传 剪贴板 发送 消息',
  ),
  _Destination(
    _ShellTab.devices,
    3,
    '远程桌面',
    Icons.desktop_windows_outlined,
    AppIconGlyph.remoteDesktop,
    '互联',
    '共享 屏幕 控制',
  ),
  _Destination(
    _ShellTab.storage,
    0,
    '存储',
    Icons.storage_outlined,
    AppIconGlyph.storage,
    '数据',
    '存储池 容量 配额',
  ),
  _Destination(
    _ShellTab.backup,
    0,
    '备份',
    Icons.cloud_sync_outlined,
    AppIconGlyph.backup,
    '数据',
    '自动备份 任务 规则',
  ),
  _Destination(
    _ShellTab.backup,
    1,
    '历史版本',
    Icons.history_rounded,
    AppIconGlyph.history,
    '数据',
    '快照 恢复',
  ),
  _Destination(
    _ShellTab.library,
    0,
    '文件与应用',
    Icons.folder_open_rounded,
    AppIconGlyph.folder,
    '应用',
    '全部应用',
  ),
];

const _additional = [
  _Destination(
    _ShellTab.devices,
    1,
    '局域网发现',
    Icons.radar_rounded,
    AppIconGlyph.devices,
    '设备',
    '扫描 添加设备',
  ),
  _Destination(
    _ShellTab.devices,
    2,
    '设备组',
    Icons.workspaces_outline,
    AppIconGlyph.devices,
    '设备',
    '成员',
  ),
  _Destination(
    _ShellTab.backup,
    2,
    '设备组同步',
    Icons.sync_rounded,
    AppIconGlyph.backup,
    '备份',
    '镜像',
  ),
  _Destination(
    _ShellTab.backup,
    3,
    '备份位置',
    Icons.folder_open_outlined,
    AppIconGlyph.folder,
    '备份',
    '备份目录',
  ),
  _Destination(
    _ShellTab.backup,
    4,
    '文件版本',
    Icons.inventory_2_outlined,
    AppIconGlyph.history,
    '历史版本',
    '版本归档',
  ),
  _Destination(
    _ShellTab.backup,
    5,
    '修复校验',
    Icons.verified_user_outlined,
    AppIconGlyph.shieldCheck,
    '存储',
    '巡检 完整性',
  ),
  _Destination(
    _ShellTab.backup,
    6,
    '恢复记录',
    Icons.restore_page_outlined,
    AppIconGlyph.history,
    '历史版本',
  ),
];

AppIconGlyph _libraryGlyph(int sectionIndex) {
  return switch (sectionIndex) {
    0 => AppIconGlyph.folder,
    1 => AppIconGlyph.remoteDesktop,
    2 => AppIconGlyph.overview,
    3 => AppIconGlyph.search,
    4 => AppIconGlyph.transfer,
    5 => AppIconGlyph.backup,
    6 => AppIconGlyph.history,
    7 => AppIconGlyph.storage,
    8 => AppIconGlyph.more,
    9 => AppIconGlyph.schedule,
    10 => AppIconGlyph.storage,
    11 => AppIconGlyph.more,
    12 => AppIconGlyph.devices,
    _ => AppIconGlyph.folder,
  };
}

String _libraryGroup(int index) => switch (index) {
      <= 3 => '文件与媒体',
      <= 6 => '协作与同步',
      _ => '存储与运维',
    };

final _libraryEntries = [
  for (final (i, k) in sections.keys.indexed)
    _Destination(
      _ShellTab.library,
      i,
      k,
      sections[k]!,
      _libraryGlyph(i),
      _libraryGroup(i),
    ),
];

AppIconGlyph _settingsGlyph(SettingsSection section) => switch (section) {
      SettingsSection.general => AppIconGlyph.general,
      SettingsSection.appearance => AppIconGlyph.appearance,
      SettingsSection.backup => AppIconGlyph.backupPolicy,
      SettingsSection.webSecurity => AppIconGlyph.webSecurity,
      SettingsSection.serviceDiag => AppIconGlyph.serviceDiag,
      SettingsSection.about => AppIconGlyph.about,
    };

final _preferences = [
  for (final section in SettingsSection.values)
    _Destination(
      _ShellTab.settings,
      section.index,
      section.label,
      section.icon,
      _settingsGlyph(section),
      '设置',
      [
        section.description,
        if (section == SettingsSection.appearance) '片头 开场动画 启动 播放 皮肤',
        if (section == SettingsSection.serviceDiag) '公网 IPv6 直连 端口 重启',
      ].join(' '),
    ),
];

/// 搜索命令结果：显式区分目的地跳转、查看指定设备详情、发给指定设备三种用户意图。
sealed class _SearchResult {
  const _SearchResult();
}

class _SearchNavigateResult extends _SearchResult {
  const _SearchNavigateResult(this.destination);
  final _Destination destination;
}

class _SearchInspectPeerResult extends _SearchResult {
  const _SearchInspectPeerResult(this.peer);
  final PairedPeerModel peer;
}

class _SearchSendToPeerResult extends _SearchResult {
  const _SearchSendToPeerResult(this.peer);
  final PairedPeerModel peer;
}

class _SearchButton extends StatefulWidget {
  const _SearchButton({required this.onTap});
  final VoidCallback onTap;

  @override
  State<_SearchButton> createState() => _SearchButtonState();
}

class _SearchButtonState extends State<_SearchButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    return Semantics(
      button: true,
      label: '搜索功能或设备，快捷键 Ctrl K',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: _hovered ? neu.surface : neu.insetSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(
              color: _hovered ? neu.controlOutline : neu.hairlineBorder,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: widget.onTap,
            child: Container(
              // 尺寸例外（四段式）：
              // 默认规则：桌面中等输入框高度为 36px；
              // 这里为何偏离：居中嵌入 54px 标题栏内需要留出上下视觉余量，同时允许大字缩放自动增高；
              // 只在什么条件生效：仅用于标题栏及非 Windows 桌面侧栏顶部的搜索触发胶囊；
              // 怎样确认没有误伤：1.25x 大字缩放与 218px 侧栏宽度下不裁切且整胶囊保持点击命中。
              constraints: const BoxConstraints(
                minHeight: 32,
                maxWidth: 312,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
              child: Row(
                children: <Widget>[
                  AppSvgIcon(
                    AppIconGlyph.search,
                    size: 15,
                    color: neu.textSecondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '搜索功能或设备',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: neu.textSecondary,
                          ),
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: neu.surface,
                      borderRadius: const BorderRadius.all(Radius.circular(5)),
                      border: Border.all(color: neu.hairlineBorder),
                    ),
                    child: Text(
                      'Ctrl K',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            fontSize: 11,
                            color: neu.textSecondary,
                          ),
                    ),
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

class _WorkspaceSearch extends StatefulWidget {
  const _WorkspaceSearch({required this.bridge});
  final LanVaultBridge bridge;

  @override
  State<_WorkspaceSearch> createState() => _WorkspaceSearchState();
}

class _WorkspaceSearchState extends State<_WorkspaceSearch> {
  final TextEditingController _queryController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  String _query = '';
  int _highlightedIndex = 0;

  @override
  void initState() {
    super.initState();
    _queryController.addListener(_onQueryChanged);
  }

  void _onQueryChanged() {
    final nextQuery = _queryController.text.trim().toLowerCase();
    if (nextQuery != _query) {
      setState(() {
        _query = nextQuery;
        _highlightedIndex = 0;
      });
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    }
  }

  @override
  void dispose() {
    _queryController
      ..removeListener(_onQueryChanged)
      ..dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollHighlightedIntoView(int index) {
    if (!_scrollController.hasClients) return;
    const approxItemExtent = 54.0;
    final target = (index * approxItemExtent)
        .clamp(0.0, _scrollController.position.maxScrollExtent);
    final current = _scrollController.offset;
    final viewport = _scrollController.position.viewportDimension;
    if (target < current || target + approxItemExtent > current + viewport) {
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
      );
    }
  }

  List<_SearchEntry> _buildEntries() {
    final peers = widget.bridge.pairedPeersNotifier.value
        .where((peer) => [peer.deviceName, peer.deviceId, peer.ip ?? '']
            .join(' ')
            .toLowerCase()
            .contains(_query))
        .toList(growable: false);
    final workspaces = [..._destinations, ..._additional]
        .where((entry) => entry.tab != _ShellTab.library)
        .where((entry) => [entry.label, entry.group, entry.keywords]
            .join(' ')
            .toLowerCase()
            .contains(_query))
        .toList(growable: false);
    final prefs = _preferences
        .where((entry) => [entry.label, entry.group, entry.keywords]
            .join(' ')
            .toLowerCase()
            .contains(_query))
        .toList(growable: false);

    return <_SearchEntry>[
      for (final peer in peers) _SearchEntry.peer(peer),
      for (final dest in workspaces) _SearchEntry.destination(dest, '功能与页面'),
      for (final pref in prefs) _SearchEntry.destination(pref, '设置'),
      for (final (i, k) in sections.keys.indexed)
        if (_query.isNotEmpty && k.contains(_query))
          _SearchEntry.destination(
              _Destination(_ShellTab.library, i, k, sections[k]!,
                  _libraryGlyph(i), '应用'),
              '应用'),
      if (_query.isNotEmpty)
        _SearchEntry.destination(
            _Destination(_ShellTab.library, 0, '搜索文件 · $_query',
                Icons.search, AppIconGlyph.search, '文件', '', _query),
            '文件'),
    ];
  }

  void _activate(_SearchEntry entry) {
    if (entry.peer != null) {
      Navigator.of(context).pop(_SearchInspectPeerResult(entry.peer!));
      return;
    }
    Navigator.of(context).pop(_SearchNavigateResult(entry.destination!));
  }

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final text = Theme.of(context).textTheme;
    final entries = _buildEntries();
    final safeIndex =
        entries.isEmpty ? 0 : _highlightedIndex.clamp(0, entries.length - 1);

    // 统一维护键盘上下移动（含长按 KeyRepeatEvent）、自动滚入视口、回车执行当前高亮项、Esc 关闭退出，
    // 消除旧版列表首项与回车动作不一致的误操作风险。
    return Focus(
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        if (event.logicalKey == LogicalKeyboardKey.escape) {
          Navigator.of(context).maybePop();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
            entries.isNotEmpty) {
          final next = (safeIndex + 1) % entries.length;
          setState(() => _highlightedIndex = next);
          _scrollHighlightedIntoView(next);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
            entries.isNotEmpty) {
          final prev = (safeIndex - 1 + entries.length) % entries.length;
          setState(() => _highlightedIndex = prev);
          _scrollHighlightedIntoView(prev);
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
          if (entries.isNotEmpty) {
            _activate(entries[safeIndex]);
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      child: NeuDialog(
        title: '快速前往',
        subtitle: '方向键选择，Enter 打开高亮项，Esc 关闭。',
        maxWidth: 540,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            NeuInsetField(
              controller: _queryController,
              autofocus: true,
              hint: '输入功能、设备名称或 IP',
              prefixIcon: Icons.search_rounded,
              suffixWidget: _query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清空搜索',
                      icon: const Icon(Icons.close_rounded, size: 16),
                      onPressed: () => _queryController.clear(),
                    ),
              onSubmitted: (_) {
                if (entries.isNotEmpty) {
                  _activate(entries[safeIndex]);
                }
              },
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: (MediaQuery.sizeOf(context).height * .46)
                  .clamp(180.0, 390.0),
              child: entries.isEmpty
                  ? Center(
                      child: NeuEmptyState(
                        glyph: AppIconGlyph.search,
                        title: '没有匹配的功能或已配对设备',
                        subtitle: '尝试搜索设备名称、IP 地址，或输入“备份”“快照”“皮肤”等功能词。',
                      ),
                    )
                  : ListView.builder(
                      controller: _scrollController,
                      itemCount: entries.length,
                      itemBuilder: (context, i) {
                        final entry = entries[i];
                        final prevSection =
                            i > 0 ? entries[i - 1].section : null;
                        final showSectionHeader = prevSection != entry.section;
                        final highlighted = i == safeIndex;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            if (showSectionHeader)
                              Padding(
                                padding: EdgeInsets.fromLTRB(
                                  8,
                                  i == 0 ? 4 : 14,
                                  8,
                                  5,
                                ),
                                child: Text(
                                  entry.section,
                                  style: text.labelSmall?.copyWith(
                                    color: neu.slateMuted,
                                    fontWeight: FontWeight.w400,
                                  ),
                                ),
                              ),
                            _SearchResultTile(
                              entry: entry,
                              highlighted: highlighted,
                              onHover: () {
                                if (_highlightedIndex != i) {
                                  setState(() => _highlightedIndex = i);
                                }
                              },
                              onPrimaryTap: () => _activate(entry),
                              onSendToPeer: entry.peer == null
                                  ? null
                                  : () => Navigator.of(context).pop(
                                        _SearchSendToPeerResult(
                                          entry.peer!,
                                        ),
                                      ),
                            ),
                          ],
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchEntry {
  const _SearchEntry._({
    required this.section,
    this.peer,
    this.destination,
  });

  factory _SearchEntry.peer(PairedPeerModel peer) =>
      _SearchEntry._(section: '已配对设备', peer: peer);

  factory _SearchEntry.destination(_Destination dest, String section) =>
      _SearchEntry._(section: section, destination: dest);

  final String section;
  final PairedPeerModel? peer;
  final _Destination? destination;
}

class _SearchResultTile extends StatelessWidget {
  const _SearchResultTile({
    required this.entry,
    required this.highlighted,
    required this.onHover,
    required this.onPrimaryTap,
    this.onSendToPeer,
  });

  final _SearchEntry entry;
  final bool highlighted;
  final VoidCallback onHover;
  final VoidCallback onPrimaryTap;
  final VoidCallback? onSendToPeer;

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final text = Theme.of(context).textTheme;
    final peer = entry.peer;
    final dest = entry.destination;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => onHover(),
      child: Material(
        color: highlighted ? neu.insetSurface : Colors.transparent,
        borderRadius: const BorderRadius.all(Radius.circular(8)),
        child: InkWell(
          borderRadius: const BorderRadius.all(Radius.circular(8)),
          onTap: onPrimaryTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              borderRadius: const BorderRadius.all(Radius.circular(8)),
              border: Border.all(
                color: highlighted ? neu.hairlineBorder : Colors.transparent,
              ),
            ),
            child: Row(
              children: <Widget>[
                AppSvgIcon(
                  peer != null ? AppIconGlyph.devices : dest!.glyph,
                  size: 16,
                  color: highlighted ? neu.textPrimary : neu.textSecondary,
                  active: highlighted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        peer != null ? peer.deviceName : dest!.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleSmall?.copyWith(
                          color: neu.textPrimary,
                          // 保持恒定 w500，靠高亮底色与 Enter 键帽表达选中，避免移动方向键时文字跳宽。
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (peer != null)
                        Text(
                          '${peer.osType} · ${peer.presenceLabel}'
                          '${peer.ip == null ? '' : ' · ${formatEndpoint(peer.ip!, peer.port)}'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.labelSmall?.copyWith(
                            color: neu.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (peer != null) ...<Widget>[
                  Text(
                    '查看详情',
                    style: text.labelSmall?.copyWith(
                      color: highlighted ? neu.textPrimary : neu.textSecondary,
                    ),
                  ),
                  if (onSendToPeer != null) ...<Widget>[
                    const SizedBox(width: 8),
                    NeuButton(
                      size: ControlSize.small,
                      label: '发给此设备',
                      onPressed: onSendToPeer,
                    ),
                  ],
                ] else ...<Widget>[
                  if (dest!.group.isNotEmpty)
                    Text(
                      dest.group,
                      style: text.labelSmall?.copyWith(color: neu.textSecondary),
                    ),
                  if (highlighted) ...<Widget>[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: neu.surface,
                        borderRadius: const BorderRadius.all(Radius.circular(4)),
                        border: Border.all(color: neu.hairlineBorder),
                      ),
                      child: Text(
                        'Enter',
                        style: text.labelSmall?.copyWith(
                          fontSize: 10.5,
                          color: neu.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 导航分组提示：不可点击、不参与 Tab 焦点遍历、小号细字弱对比，通过组前大留白（22px）
/// 与组后小留白（6px）建立视觉归属，刻意与下方带 SVG 的 15px 粗体栏目名错开。
class _NavGroupHeader extends StatelessWidget {
  const _NavGroupHeader(this.label, {this.isFirst = false});

  final String label;
  final bool isFirst;

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    return ExcludeFocus(
      child: Semantics(
        header: true,
        child: Padding(
          // 对齐例外（四段式）：
          // 默认规则：同列垂直列表左缘对齐；
          // 这里为何偏离：按用户参考图，不可点击分类提示（x=24）与带 SVG 的栏目名称（SVG 盒 x=25、中文名 x=52）形成阶梯隶属关系；
          // 只在什么条件生效：仅作用于桌面侧栏分组名（互联/数据/设置）；
          // 怎样确认没有误伤：redesign_verification_test.dart 校验组名非可聚焦、11.5px w400 且所有栏目中文名左缘误差 ≤0.5px。
          padding: EdgeInsets.fromLTRB(12, isFirst ? 4 : 22, 8, 6),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontSize: 11.5,
                  height: 16 / 11.5,
                  fontWeight: FontWeight.w400,
                  // 浅色下保持完整 textSecondary 以在 chromeSurface 上达 ≥4.5:1 对比度。
                  color: neu.isDark
                      ? neu.textSecondary.withValues(alpha: 0.86)
                      : neu.textSecondary,
                ),
          ),
        ),
      ),
    );
  }
}

class _DesktopNavRail extends StatelessWidget {
  const _DesktopNavRail({
    required this.bridge,
    required this.roleMode,
    required this.device,
    required this.backup,
    required this.settings,
    required this.library,
    required this.selectedTab,
    required this.showBrandHeader,
    required this.onNavigate,
    required this.onBack,
    required this.onSearch,
  });

  final LanVaultBridge bridge;
  final ValueNotifier<RoleMode> roleMode;
  final ValueNotifier<int> device;
  final ValueNotifier<int> backup;
  final ValueNotifier<SettingsSection> settings;
  final ValueNotifier<int> library;
  final _ShellTab selectedTab;
  final bool showBrandHeader;
  final void Function(_ShellTab, int) onNavigate;
  final VoidCallback onBack;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final inSettings = selectedTab == _ShellTab.settings;
    final inLibrary = selectedTab == _ShellTab.library;
    final inSecondary = inSettings || inLibrary;
    final entries = inSettings
        ? _preferences
        : inLibrary
            ? _libraryEntries
            : _destinations;
    return Container(
      key: const ValueKey('workspace-rail'),
      width: NeuTokens.railWidth,
      decoration: BoxDecoration(
        color: neu.chromeSurface,
        border: Border(
          right: BorderSide(
            color: neu.dividerSubtle.withValues(alpha: 0.78),
          ),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (showBrandHeader) ...<Widget>[
            const Padding(
              padding: EdgeInsets.only(left: 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: BrandLogoFull(height: 30),
              ),
            ),
            const SizedBox(height: 14),
            _SearchButton(onTap: onSearch),
            const SizedBox(height: 12),
          ],
          if (inSecondary) ...<Widget>[
            // 每次进入二级目录（设置 / 文件与应用）按 PageStorageKey 重建子树，
            // 返回按钮与下方条目统一按从上到下的顺序错峰浮现；目录内切换条目只重建选中态，不重播。
            NeuStaggeredFadeIn(
              key: ValueKey('rail-secondary-${selectedTab.name}'),
              index: 0,
              child: _RailBackButton(onTap: onBack),
            ),
            const SizedBox(height: 14),
          ],
          Expanded(
            child: ListenableBuilder(
              listenable: Listenable.merge(
                [device, backup, settings, library, bridge.pairedPeersNotifier],
              ),
              builder: (context, _) {
                final index = switch (selectedTab) {
                  _ShellTab.devices => device.value == 3 ? 3 : 0,
                  _ShellTab.backup => [1, 4, 6].contains(backup.value) ? 1 : 0,
                  _ShellTab.settings => settings.value.index,
                  _ShellTab.library => library.value,
                  _ => 0,
                };
                final selected =
                    selectedTab == _ShellTab.backup && backup.value == 5
                        ? _ShellTab.storage
                        : selectedTab;
                // 二级目录下按分组标题 + 条目的实际渲染顺序连续编号（返回按钮占 0），
                // 使整列一个接一个浮现；主导航不包动画。
                var revealIndex = 1;
                Widget reveal(Widget child) {
                  if (!inSecondary) return child;
                  return NeuStaggeredFadeIn(
                    index: revealIndex++,
                    child: child,
                  );
                }

                final rows = <Widget>[];
                for (final (i, item) in entries.indexed) {
                  if (i == 0
                      ? inSecondary
                      : entries[i - 1].group != item.group) {
                    rows.add(
                      reveal(
                        _NavGroupHeader(item.group, isFirst: i == 0),
                      ),
                    );
                  }
                  rows.add(
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: reveal(
                        NavRailItem(
                          key: ValueKey('nav-${item.tab.name}-${item.index}'),
                          label: item.label,
                          icon: item.icon,
                          selectedIcon: item.icon,
                          svgGlyph: item.glyph,
                          selected: item.tab == selected && item.index == index,
                          count: item.tab == _ShellTab.devices && item.index == 0
                              ? bridge.pairedPeersNotifier.value.length
                              : null,
                          countUnit: ' 台',
                          onTap: () => onNavigate(item.tab, item.index),
                        ),
                      ),
                    ),
                  );
                }
                return SingleChildScrollView(
                  key: PageStorageKey('navigation-${selectedTab.name}'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: rows,
                  ),
                );
              },
            ),
          ),
          if (!inSecondary) ...<Widget>[
            // 底部服务状态条：与主导航栏目区隔，清晰表达当前本机服务实况，
            // 点击直达「设置 > 服务与诊断」排查或重启。
            ListenableBuilder(
              listenable: Listenable.merge(
                <Listenable>[bridge.serverRunningNotifier, roleMode],
              ),
              builder: (context, _) => _RailServiceFooter(
                running: bridge.serverRunningNotifier.value,
                clientOnly: roleMode.value == RoleMode.clientOnly,
                onTap: () => onNavigate(
                  _ShellTab.settings,
                  SettingsSection.serviceDiag.index,
                ),
              ),
            ),
            Divider(
              height: 16,
              color: neu.controlOutline.withValues(alpha: .52),
            ),
            NavRailItem(
              label: '设置',
              icon: Icons.settings_outlined,
              selectedIcon: Icons.settings,
              svgGlyph: AppIconGlyph.settings,
              selected: false,
              onTap: () => onNavigate(_ShellTab.settings, settings.value.index),
            ),
          ],
        ],
      ),
    );
  }
}

class _RailBackButton extends StatefulWidget {
  const _RailBackButton({required this.onTap});
  final VoidCallback onTap;

  @override
  State<_RailBackButton> createState() => _RailBackButtonState();
}

class _RailBackButtonState extends State<_RailBackButton> {
  bool _hovered = false;
  bool _focused = false;

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter ||
        event.logicalKey == LogicalKeyboardKey.space) {
      widget.onTap();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final active = _hovered || _focused;
    return Semantics(
      button: true,
      label: '返回工作台',
      child: Focus(
        onKeyEvent: _handleKey,
        onFocusChange: (focused) => setState(() => _focused = focused),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: NeuMotion.resolvePress(context),
              padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
              decoration: BoxDecoration(
                color: _hovered ? neu.insetSurface : Colors.transparent,
                borderRadius: const BorderRadius.all(Radius.circular(8)),
                border: Border.all(
                  color: _focused
                      ? neu.accent
                      : (_hovered ? neu.hairlineBorder : Colors.transparent),
                ),
              ),
              child: Row(
                children: <Widget>[
                  AppSvgIcon(
                    AppIconGlyph.back,
                    size: 16,
                    color: active ? neu.textPrimary : neu.textSecondary,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '返回工作台',
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: active ? neu.textPrimary : neu.textSecondary,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                        ),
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

class _RailServiceFooter extends StatefulWidget {
  const _RailServiceFooter({
    required this.running,
    required this.clientOnly,
    required this.onTap,
  });

  final bool running;
  final bool clientOnly;
  final VoidCallback onTap;

  @override
  State<_RailServiceFooter> createState() => _RailServiceFooterState();
}

class _RailServiceFooterState extends State<_RailServiceFooter> {
  bool _hovered = false;
  bool _focused = false;

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter ||
        event.logicalKey == LogicalKeyboardKey.space) {
      widget.onTap();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final active = _hovered || _focused;
    final label = widget.clientOnly && !widget.running
        ? '仅客户端模式'
        : (widget.running ? '本机服务运行中' : '本机服务未启动');
    final dotColor = widget.clientOnly && !widget.running
        ? neu.accent
        : (widget.running ? neu.healthy : neu.warning);
    return Semantics(
      button: true,
      label: '$label，点击打开服务与诊断',
      child: Tooltip(
        message: '查看本机服务与网络诊断',
        child: Focus(
          onKeyEvent: _handleKey,
          onFocusChange: (focused) => setState(() => _focused = focused),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: AnimatedContainer(
                duration: NeuMotion.resolvePress(context),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: _hovered ? neu.insetSurface : Colors.transparent,
                  borderRadius: const BorderRadius.all(Radius.circular(8)),
                  border: Border.all(
                    color: _focused ? neu.accent : Colors.transparent,
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: dotColor,
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color:
                                  active ? neu.textPrimary : neu.textSecondary,
                              fontWeight: FontWeight.w400,
                            ),
                      ),
                    ),
                    AppSvgIcon(
                      AppIconGlyph.chevronRight,
                      size: 13,
                      strokeWidth: 1.75,
                      color: active ? neu.textPrimary : neu.slateMuted,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
