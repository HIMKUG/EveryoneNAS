import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/nav_icons.dart';
import '../theme/neu_theme.dart';

// 导航 / 可点击工作区栏目项（桌面主侧栏与设置目录共用）。
// 职责：代表可打开的工作区入口，区别于上方不可点击的小号弱字分类提示（互联/数据/设置）。
// 视觉阶梯：左缘预留 17px 线性 SVG 槽位，图文间距 10px，中文名称采用 15/22 真实 Bold 700
// 与主墨色，与 11.5/16 Normal 350 的分类提示形成字号、字重、图标、缩进四重区分；
// 选中态与常态保持相同字重与占位宽，防止切换栏目时文字跳动。
class NavRailItem extends StatefulWidget {
  const NavRailItem({
    super.key,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.selected,
    required this.onTap,
    this.svgGlyph,
    this.paintSelectedSurface = true,
    this.count,
    this.countUnit,
  });

  final String label;
  final int? count;
  final String? countUnit;
  final IconData icon;
  final IconData selectedIcon;
  final AppIconGlyph? svgGlyph;
  final bool selected;
  final VoidCallback onTap;
  final bool paintSelectedSurface;

  @override
  State<NavRailItem> createState() => _NavRailItemState();
}

class _NavRailItemState extends State<NavRailItem> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'NavRailItem');
  bool _focused = false;
  bool _hovered = false;
  bool _pressed = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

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
    // 常态栏目使用接近主墨色的强对比前景色，避免与分类提示同灰而失去可点击辨识度。
    final restForeground =
        Color.lerp(neu.textPrimary, neu.textSecondary, 0.14)!;
    final foreground =
        widget.selected || _hovered || _focused ? neu.textPrimary : restForeground;
    final iconColor = widget.selected
        ? neu.textPrimary
        : (_hovered || _focused
            ? neu.textPrimary
            : Color.lerp(neu.textPrimary, neu.textSecondary, 0.28)!);
    final pressDuration = NeuMotion.resolvePress(context);
    final pressCurve = NeuMotion.resolvePressCurve(context);
    final reduced = NeuMotion.isReduced(context);
    final targetScale = (_pressed && !reduced) ? 0.982 : 1.0;
    final showSelection = widget.selected && widget.paintSelectedSurface;
    final semanticName = widget.count != null
        ? '${widget.label}，${widget.count}${widget.countUnit ?? ' 项'}'
        : widget.label;

    return RepaintBoundary(
      child: Semantics(
        button: true,
        selected: widget.selected,
        label: semanticName,
        child: Focus(
          focusNode: _focusNode,
          onKeyEvent: _handleKey,
          onFocusChange: (focused) => setState(() => _focused = focused),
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
              onTap: widget.onTap,
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(end: targetScale),
                duration: pressDuration,
                curve: pressCurve,
                builder: (context, scale, child) {
                  return Transform.scale(
                    scale: scale,
                    alignment: Alignment.center,
                    child: child,
                  );
                },
                child: LightSurface(
                  radius: 8,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 40),
                    padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
                    decoration: BoxDecoration(
                      color: showSelection
                          ? Color.alphaBlend(
                              neu.surface.withValues(
                                alpha: neu.isDark ? 0.85 : 0.96,
                              ),
                              neu.chromeSurface,
                            )
                          : _hovered
                              ? neu.insetSurface
                              : null,
                      borderRadius: const BorderRadius.all(Radius.circular(8)),
                      border: Border.all(
                        width: 1,
                        color: _focused
                            ? (widget.selected ? neu.textPrimary : neu.accent)
                            : (showSelection
                                ? neu.hairlineBorder.withValues(
                                    alpha: neu.isDark ? 0.85 : 0.65,
                                  )
                                : Colors.transparent),
                      ),
                      // 焦点强调采用外扩微阴影，避免切换边框线宽导致图标与文字水平跳动 0.5px。
                      boxShadow: <BoxShadow>[
                        if (showSelection) ...neu.controlShadows,
                        if (_focused)
                          BoxShadow(
                            color: (widget.selected
                                    ? neu.textPrimary
                                    : neu.accent)
                                .withValues(alpha: 0.25),
                            spreadRadius: 1,
                            blurRadius: 0,
                          ),
                      ],
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: <Widget>[
                        // 对齐例外（四段式）：
                        // 默认规则：图文混排常按文本基线排齐；
                        // 这里为何偏离：17px 线性 SVG 与 15/22 思源黑体中文方块字面中心居中对齐，视觉更稳；
                        // 只在什么条件生效：仅用于桌面主侧栏与设置目录的 NavRailItem 行；
                        // 怎样确认没有误伤：在 redesign_verification_test.dart 与浅/深/1.25x 截图验收所有栏目文字左缘共线（误差 ≤0.5px）。
                        if (widget.svgGlyph != null)
                          AppSvgIcon(
                            widget.svgGlyph!,
                            size: 17,
                            color: iconColor,
                            active: widget.selected,
                          )
                        else
                          Icon(
                            widget.selected ? widget.selectedIcon : widget.icon,
                            size: 17,
                            color: iconColor,
                          ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ExcludeSemantics(
                            child: Text(
                              widget.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .labelLarge
                                  ?.copyWith(
                                    color: foreground,
                                    fontSize: 15,
                                    height: 22 / 15,
                                    // 真实 SourceHanSansOLD-Bold (700)，常态与选中态保持同字重避免跳宽。
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                          ),
                        ),
                        if (widget.count != null) ...<Widget>[
                          const SizedBox(width: 8),
                          ExcludeSemantics(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minWidth: 22),
                              child: Text(
                                widget.count.toString(),
                                textAlign: TextAlign.right,
                                style: Theme.of(context)
                                    .textTheme
                                    .labelMedium
                                    ?.copyWith(
                                      color: widget.selected
                                          ? neu.textPrimary
                                              .withValues(alpha: 0.72)
                                          : neu.textSecondary,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w400,
                                      fontFeatures: const <FontFeature>[
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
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
