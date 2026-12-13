import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/nav_icons.dart';
import '../theme/neu_theme.dart';
import '../theme/skins.dart';

// 公共语义控件库：从“控件职责 -> 状态与后果 -> 可见线索”出发统一各页交互。
// 设计依据：docs/handoff/2026-12-13-UI-HANDOFF.md 第 0、2、3、4 节及
// UI-DESIGN-COVERAGE.md 01–12 维规范。避免把只读状态、导航入口和命令动作
// 都渲染成同字重同灰度的平铺文本。

/// 分区标题栏：左侧为分区名 + 可选弱化集合计数 + 截断说明，右侧为明确可点击的集合入口。
/// 与“实时 · 增量”“12-12 22:35”等只读元数据拉开区分：右侧动作带箭头线索、悬停胶囊底和焦点框。
class WorkspaceSectionHeader extends StatelessWidget {
  const WorkspaceSectionHeader({
    super.key,
    required this.title,
    this.count,
    this.truncationHint,
    this.actionLabel,
    this.onAction,
    this.warning = false,
  });

  final String title;
  final int? count;
  final String? truncationHint;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final text = Theme.of(context).textTheme;
    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: WorkspaceGrid.slot(context, WorkspaceGrid.heading, 16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleMedium?.copyWith(
                    color: warning ? neu.warning : neu.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (count != null)
                  Text(
                    '$count',
                    style: text.labelMedium?.copyWith(
                      color: neu.textSecondary,
                      fontWeight: FontWeight.w400,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                if (truncationHint != null && truncationHint!.isNotEmpty)
                  Text(
                    truncationHint!,
                    style: text.labelSmall?.copyWith(
                      color: neu.slateMuted,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
              ],
            ),
          ),
          if (actionLabel != null &&
              actionLabel!.isNotEmpty &&
              onAction != null)
            WorkspaceLinkAction(
              label: actionLabel!,
              onPressed: onAction!,
            ),
        ],
      ),
    );
  }
}

/// 分区级 / 次级跳转触发器。
/// 为何不直接用无修饰的灰色文字：在静止画面中灰色纯文本与时间/状态标签难以分辨。
/// 这里以主墨色偏重（或主题强调色）文字配 13px 右箭头和明确悬停底，提供即时可点击线索，
/// 同时比实心主按钮和描边次按钮更轻，不抢主任务焦点。
class WorkspaceLinkAction extends StatefulWidget {
  const WorkspaceLinkAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.showChevron = true,
    this.semanticLabel,
  });

  final String label;
  final VoidCallback onPressed;
  final bool showChevron;
  final String? semanticLabel;

  @override
  State<WorkspaceLinkAction> createState() => _WorkspaceLinkActionState();
}

class _WorkspaceLinkActionState extends State<WorkspaceLinkAction> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'WorkspaceLinkAction');
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    // 使用 hasPrimaryFocus，避免子按钮获得键盘焦点时整行外框也一并亮起。
    if (_focusNode.hasPrimaryFocus != _focused) {
      setState(() => _focused = _focusNode.hasPrimaryFocus);
    }
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter ||
        event.logicalKey == LogicalKeyboardKey.space) {
      widget.onPressed();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final isMobile = MediaQuery.sizeOf(context).width < NeuTokens.breakpointWide;
    final fg = _hovered || _focused ? neu.textPrimary : neu.accent;
    // 默认黑白皮肤下 accent 即为墨色/浅白，与次级灰拉开清晰反差；彩色皮肤则呈现强调色。
    final restFg = neu.skinId == defaultSkinId
        ? Color.lerp(neu.textPrimary, neu.textSecondary, 0.22)!
        : neu.accent;
    final effectiveFg = _hovered || _focused ? neu.textPrimary : restFg;
    return Semantics(
      button: true,
      label: widget.semanticLabel ?? widget.label,
      child: Focus(
        focusNode: _focusNode,
        onKeyEvent: _handleKey,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() {
            _hovered = false;
            _pressed = false;
          }),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _pressed = true),
            onTapUp: (_) => setState(() => _pressed = false),
            onTapCancel: () => setState(() => _pressed = false),
            onTap: widget.onPressed,
            child: AnimatedContainer(
              duration: NeuMotion.resolvePress(context),
              curve: NeuMotion.resolvePressCurve(context),
              constraints: BoxConstraints(
                minHeight:
                    isMobile ? NeuTokens.minMobileTouchTarget : 28,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: _pressed
                    ? neu.surfacePressed
                    : (_hovered ? neu.insetSurface : Colors.transparent),
                borderRadius: const BorderRadius.all(Radius.circular(6)),
                border: Border.all(
                  color: _focused
                      ? fg
                      : (_hovered ? neu.hairlineBorder : Colors.transparent),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    widget.label,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: effectiveFg,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                  ),
                  if (widget.showChevron) ...<Widget>[
                    const SizedBox(width: 2),
                    AppSvgIcon(
                      AppIconGlyph.chevronRight,
                      size: 13,
                      color: effectiveFg,
                      strokeWidth: 1.75,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 就地单选菜单触发器项模型（例如备份任务调度策略：实时 / 每日 / 手动）。
@immutable
class WorkspaceMenuChoice<T> {
  const WorkspaceMenuChoice({
    required this.value,
    required this.label,
    this.subtitle,
  });

  final T value;
  final String label;
  final String? subtitle;
}

/// 就地单选触发器：用 1px 描边胶囊 + 明确下拉箭头区分“可调整选项”与静态状态徽章。
/// 适用场景：备份规则行内直接切换调度计划，切换期间显示写入态，失败时由上层回滚。
class WorkspaceActionTrigger<T> extends StatefulWidget {
  const WorkspaceActionTrigger({
    super.key,
    required this.value,
    required this.label,
    required this.choices,
    required this.onSelected,
    this.loading = false,
    this.enabled = true,
    this.tooltip,
    this.semanticLabel,
    this.leadingIcon,
  });

  final T value;
  final String label;
  final List<WorkspaceMenuChoice<T>> choices;
  final ValueChanged<T> onSelected;
  final bool loading;
  final bool enabled;
  final String? tooltip;
  final String? semanticLabel;
  final AppIconGlyph? leadingIcon;

  @override
  State<WorkspaceActionTrigger<T>> createState() =>
      _WorkspaceActionTriggerState<T>();
}

class _WorkspaceActionTriggerState<T> extends State<WorkspaceActionTrigger<T>> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'WorkspaceActionTrigger');
  bool _hovered = false;
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    // 使用 hasPrimaryFocus，避免子按钮获得键盘焦点时整行外框也一并亮起。
    if (_focusNode.hasPrimaryFocus != _focused) {
      setState(() => _focused = _focusNode.hasPrimaryFocus);
    }
  }

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final active = widget.enabled && !widget.loading;
    final compact = MediaQuery.sizeOf(context).width < NeuTokens.breakpointWide;

    final triggerSurface = AnimatedContainer(
      duration: NeuMotion.resolvePress(context),
      constraints: BoxConstraints(
        minHeight: compact ? NeuTokens.minMobileTouchTarget : 28,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: !active
            ? neu.insetSurface
            : (_hovered ? neu.hoverSurface : neu.surface),
        borderRadius: const BorderRadius.all(Radius.circular(7)),
        border: Border.all(
          color: _focused
              ? neu.accent
              : (_hovered && active ? neu.controlOutline : neu.hairlineBorder),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (widget.loading) ...<Widget>[
            SizedBox.square(
              dimension: 12,
              child: CircularProgressIndicator(
                strokeWidth: 1.6,
                color: neu.accent,
              ),
            ),
            const SizedBox(width: 6),
          ] else if (widget.leadingIcon != null) ...<Widget>[
            AppSvgIcon(
              widget.leadingIcon!,
              size: 13,
              color: active ? neu.textSecondary : neu.slateMuted,
            ),
            const SizedBox(width: 5),
          ],
          Text(
            widget.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: active ? neu.textPrimary : neu.textSecondary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                ),
          ),
          const SizedBox(width: 4),
          AppSvgIcon(
            AppIconGlyph.chevronDown,
            size: 13,
            color: active ? neu.textSecondary : neu.slateMuted,
            strokeWidth: 1.8,
          ),
        ],
      ),
    );

    return Semantics(
      button: true,
      enabled: active,
      label: widget.semanticLabel ?? '${widget.label}，点击切换',
      child: Focus(
        focusNode: _focusNode,
        canRequestFocus: false,
        skipTraversal: true,
        child: MouseRegion(
          cursor: active
              ? SystemMouseCursors.click
              : SystemMouseCursors.forbidden,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: PopupMenuButton<T>(
            enabled: active,
            tooltip: widget.tooltip ?? '点击切换选项',
            offset: const Offset(0, 34),
            color: neu.surface,
            surfaceTintColor: Colors.transparent,
            elevation: 6,
            shape: RoundedRectangleBorder(
              borderRadius: const BorderRadius.all(Radius.circular(10)),
              side: BorderSide(color: neu.hairlineBorder),
            ),
            onSelected: widget.onSelected,
            itemBuilder: (menuContext) => <PopupMenuEntry<T>>[
              for (final choice in widget.choices)
                PopupMenuItem<T>(
                  value: choice.value,
                  child: Row(
                    children: <Widget>[
                      SizedBox(
                        width: 18,
                        child: choice.value == widget.value
                            ? Icon(
                                Icons.check_rounded,
                                size: 16,
                                color: neu.accent,
                              )
                            : null,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              choice.label,
                              style: Theme.of(menuContext)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(
                                    color: neu.textPrimary,
                                    fontWeight: choice.value == widget.value
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                            ),
                            if (choice.subtitle != null &&
                                choice.subtitle!.isNotEmpty)
                              Text(
                                choice.subtitle!,
                                style: Theme.of(menuContext)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(color: neu.textSecondary),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            child: triggerSurface,
          ),
        ),
      ),
    );
  }
}

/// 统一对象行：借鉴 Zed ListItem 与 Nextcloud FileEntryActions 的职责分离。
/// 规则：
/// - 点击整行查看/选中对象；行尾内嵌动作独立命中，不触发行点击；
/// - 关键状态（如在线/离线）常驻可读，不被悬停操作覆盖；
/// - 选中、悬停、键盘焦点分别呈现不同视觉层次，且不改变行宽或导致文字跳动。
class WorkspaceObjectRow extends StatefulWidget {
  const WorkspaceObjectRow({
    super.key,
    required this.title,
    this.subtitle,
    this.subtitleTooltip,
    this.leading,
    this.status,
    this.trailingActions = const <Widget>[],
    this.hoverActions = const <Widget>[],
    this.showChevron = false,
    this.selected = false,
    this.onTap,
    this.minHeight = WorkspaceGrid.row,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    this.showDivider = true,
    this.semanticLabel,
  });

  final String title;
  final String? subtitle;
  final String? subtitleTooltip;
  final Widget? leading;
  final Widget? status;
  final List<Widget> trailingActions;
  final List<Widget> hoverActions;
  final bool showChevron;
  final bool selected;
  final VoidCallback? onTap;
  final double minHeight;
  final EdgeInsetsGeometry padding;
  final bool showDivider;
  final String? semanticLabel;

  @override
  State<WorkspaceObjectRow> createState() => _WorkspaceObjectRowState();
}

class _WorkspaceObjectRowState extends State<WorkspaceObjectRow> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'WorkspaceObjectRow');
  bool _hovered = false;
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    // 使用 hasPrimaryFocus，避免子按钮获得键盘焦点时整行外框也一并亮起。
    if (_focusNode.hasPrimaryFocus != _focused) {
      setState(() => _focused = _focusNode.hasPrimaryFocus);
    }
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (widget.onTap == null || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter ||
        event.logicalKey == LogicalKeyboardKey.space) {
      widget.onTap!();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final text = Theme.of(context).textTheme;
    final interactive = widget.onTap != null;
    final showHoverActions =
        widget.hoverActions.isNotEmpty && (_hovered || _focused || widget.selected);

    final bgColor = widget.selected
        ? Color.alphaBlend(
            neu.accent.withValues(alpha: neu.isDark ? 0.14 : 0.075),
            neu.surface,
          )
        : (_hovered && interactive
            ? Color.alphaBlend(
                neu.textPrimary.withValues(alpha: neu.isDark ? 0.05 : 0.03),
                Colors.transparent,
              )
            : Colors.transparent);

    final subtitleWidget = widget.subtitle != null && widget.subtitle!.isNotEmpty
        ? Text(
            widget.subtitle!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.bodySmall?.copyWith(
              color: neu.textSecondary,
              fontWeight: FontWeight.w400,
            ),
          )
        : null;

    return Semantics(
      container: true,
      button: interactive,
      selected: widget.selected,
      label: widget.semanticLabel,
      child: Focus(
        focusNode: _focusNode,
        canRequestFocus: interactive,
        onKeyEvent: _handleKey,
        child: MouseRegion(
          cursor:
              interactive ? SystemMouseCursors.click : SystemMouseCursors.basic,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: widget.showDivider
                  ? Border(bottom: BorderSide(color: neu.dividerSubtle))
                  : null,
            ),
            child: LightSurface(
              radius: 8,
              enabled: interactive,
              child: AnimatedContainer(
                duration: NeuMotion.resolvePress(context),
                curve: NeuMotion.resolvePressCurve(context),
                constraints: BoxConstraints(minHeight: widget.minHeight),
                decoration: BoxDecoration(
                  color: bgColor,
                  borderRadius: const BorderRadius.all(Radius.circular(8)),
                  border: Border.all(
                    color: _focused
                        ? neu.accent
                        : (widget.selected
                            ? neu.accent.withValues(alpha: 0.25)
                            : Colors.transparent),
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.onTap,
                        child: Padding(
                          padding: widget.padding,
                          child: Row(
                            children: <Widget>[
                              if (widget.leading != null) ...<Widget>[
                                widget.leading!,
                                const SizedBox(width: 12),
                              ],
                              Expanded(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      widget.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.titleSmall?.copyWith(
                                        color: neu.textPrimary,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    if (subtitleWidget != null) ...<Widget>[
                                      const SizedBox(height: 3),
                                      if (widget.subtitleTooltip != null &&
                                          widget.subtitleTooltip!.isNotEmpty)
                                        Tooltip(
                                          message: widget.subtitleTooltip!,
                                          child: subtitleWidget,
                                        )
                                      else
                                        subtitleWidget,
                                    ],
                                  ],
                                ),
                              ),
                              if (widget.status != null) ...<Widget>[
                                const SizedBox(width: 12),
                                widget.status!,
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (widget.hoverActions.isNotEmpty)
                      // 悬停快捷区保留占位宽度（Opacity 显隐），防止鼠标移入时挤压左侧标题与状态文字跳动。
                      ExcludeFocus(
                        excluding: !showHoverActions,
                        child: IgnorePointer(
                          ignoring: !showHoverActions,
                          child: AnimatedOpacity(
                            opacity: showHoverActions ? 1.0 : 0.0,
                            duration: NeuMotion.resolvePress(context),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                for (final action in widget.hoverActions) ...<Widget>[
                                  const SizedBox(width: 4),
                                  action,
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    if (widget.trailingActions.isNotEmpty) ...<Widget>[
                      for (final action in widget.trailingActions) ...<Widget>[
                        const SizedBox(width: 4),
                        action,
                      ],
                    ],
                    if (widget.showChevron) ...<Widget>[
                      Padding(
                        padding: const EdgeInsets.only(right: 8, left: 2),
                        child: AppSvgIcon(
                          AppIconGlyph.chevronRight,
                          size: 14,
                          strokeWidth: 1.75,
                          color: _hovered || widget.selected
                              ? neu.textPrimary
                              : neu.slateMuted,
                        ),
                      ),
                    ] else if (widget.trailingActions.isNotEmpty ||
                        widget.hoverActions.isNotEmpty)
                      const SizedBox(width: 8),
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

/// 统一状态/告警/可恢复错误横幅，区分只读信息与可操作恢复路径。
class WorkspaceStatusBanner extends StatelessWidget {
  const WorkspaceStatusBanner({
    super.key,
    required this.message,
    this.title,
    this.tone = NeuStatusTone.neutral,
    this.action,
    this.dismissible = false,
    this.onDismiss,
  });

  final String? title;
  final String message;
  final NeuStatusTone tone;
  final Widget? action;
  final bool dismissible;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final text = Theme.of(context).textTheme;
    final (Color accent, Color bg, IconData icon) = switch (tone) {
      NeuStatusTone.healthy => (
          neu.healthy,
          neu.healthySoft,
          Icons.check_circle_outline_rounded,
        ),
      NeuStatusTone.warning => (
          neu.warning,
          neu.folderGoldSoft,
          Icons.warning_amber_rounded,
        ),
      NeuStatusTone.danger => (
          neu.danger,
          neu.dangerSoft,
          Icons.error_outline_rounded,
        ),
      NeuStatusTone.accent => (
          neu.accent,
          neu.accentSoft,
          Icons.info_outline_rounded,
        ),
      NeuStatusTone.neutral => (
          neu.textSecondary,
          neu.insetSurface,
          Icons.info_outline_rounded,
        ),
    };

    final isNarrow = MediaQuery.sizeOf(context).width < 520;
    final textBlock = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (title != null && title!.isNotEmpty) ...<Widget>[
          Text(
            title!,
            style: text.titleSmall?.copyWith(
              color: neu.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
        ],
        Text(
          message,
          style: text.bodySmall?.copyWith(
            color: neu.textPrimary,
            fontWeight: FontWeight.w400,
          ),
        ),
      ],
    );

    final dismissButton = dismissible && onDismiss != null
        ? IconButton(
            tooltip: '关闭提示',
            icon: Icon(Icons.close_rounded, size: 16, color: neu.textSecondary),
            constraints: BoxConstraints(
              minWidth: isNarrow ? NeuTokens.minMobileTouchTarget : 32,
              minHeight: isNarrow ? NeuTokens.minMobileTouchTarget : 32,
            ),
            onPressed: onDismiss,
          )
        : null;

    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: const BorderRadius.all(Radius.circular(10)),
          border: Border.all(
            color: tone == NeuStatusTone.neutral
                ? neu.hairlineBorder
                : accent.withValues(alpha: 0.28),
          ),
        ),
        child: isNarrow && action != null
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(icon, size: 18, color: accent),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: textBlock),
                      if (dismissButton != null) dismissButton,
                    ],
                  ),
                  const SizedBox(height: 10),
                  Align(alignment: Alignment.centerRight, child: action!),
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  Icon(icon, size: 18, color: accent),
                  const SizedBox(width: 10),
                  Expanded(child: textBlock),
                  if (action != null) ...<Widget>[
                    const SizedBox(width: 10),
                    action!,
                  ],
                  if (dismissButton != null) ...<Widget>[
                    const SizedBox(width: 4),
                    dismissButton,
                  ],
                ],
              ),
      ),
    );
  }
}

/// 集合筛选切片（支持普通切换与带 `×` 清除线索的可移除芯片）。
/// 保持选中/未选中同字重（w500）防止切换时芯片抖动；移动端触控高度满足 48px。
class WorkspaceFilterChip extends StatefulWidget {
  const WorkspaceFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.removable = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool removable;

  @override
  State<WorkspaceFilterChip> createState() => _WorkspaceFilterChipState();
}

class _WorkspaceFilterChipState extends State<WorkspaceFilterChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final isMobile = MediaQuery.sizeOf(context).width < NeuTokens.breakpointWide;
    final fg = widget.selected
        ? neu.onAccent
        : (_hovered ? neu.textPrimary : neu.textSecondary);
    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.removable ? '${widget.label}，点击移除筛选' : widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: InkWell(
          onTap: widget.onTap,
          borderRadius:
              const BorderRadius.all(Radius.circular(NeuRadius.pill)),
          child: AnimatedContainer(
            duration: NeuMotion.resolvePress(context),
            constraints: BoxConstraints(
              minHeight: isMobile ? NeuTokens.minMobileTouchTarget : 28,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: widget.selected
                  ? neu.accent
                  : (_hovered ? neu.hoverSurface : neu.surface),
              borderRadius:
                  const BorderRadius.all(Radius.circular(NeuRadius.pill)),
              border: Border.all(
                color: widget.selected
                    ? neu.accent
                    : (_hovered ? neu.controlOutline : neu.hairlineBorder),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  widget.label,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: fg,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                      ),
                ),
                if (widget.removable) ...<Widget>[
                  const SizedBox(width: 4),
                  Icon(Icons.close_rounded, size: 13, color: fg),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
