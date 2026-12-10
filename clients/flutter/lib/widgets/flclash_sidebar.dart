import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/flclash_theme.dart';

/// Destination descriptor for [FlClashSidebar].
class FlClashSidebarDestination {
  const FlClashSidebarDestination({
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// FlClash-inspired desktop sidebar (`prism_ui` NavigationSidebar motion):
/// - 250ms `Easing.standard` width interpolation (`64px` <-> `184px`)
/// - Icon pinning (zero icon jump during expand/collapse)
/// - Clipped overflow box (`ClipRect` + `OverflowBox`) so labels never reflow
/// - Staggered opacity reveal (`40% -> 100%` fade-in, early fade-out)
/// - 320ms elastic stretching vertical selection indicator
/// - Responsive `OverlayPortal` drawer when inline expansion would crowd content
class FlClashSidebar extends StatefulWidget {
  const FlClashSidebar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.expanded,
    required this.canExpandInline,
    required this.healthColor,
    required this.healthLabel,
    required this.themeMode,
    required this.onDestinationSelected,
    required this.onToggleExpanded,
    required this.onCycleTheme,
  });

  static const double compactWidth = 64.0;
  static const double expandedWidth = 184.0;
  static const Duration expandDuration = Duration(milliseconds: 250);
  static const Duration indicatorDuration = Duration(milliseconds: 320);

  final List<FlClashSidebarDestination> destinations;
  final int selectedIndex;
  final bool expanded;
  final bool canExpandInline;
  final Color healthColor;
  final String healthLabel;
  final ThemeModeOption themeMode;
  final ValueChanged<int> onDestinationSelected;
  final VoidCallback onToggleExpanded;
  final VoidCallback onCycleTheme;

  @override
  State<FlClashSidebar> createState() => _FlClashSidebarState();
}

class _FlClashSidebarState extends State<FlClashSidebar>
    with TickerProviderStateMixin {
  final OverlayPortalController _overlayController = OverlayPortalController();

  late final AnimationController _inlineController = AnimationController(
    vsync: this,
    duration: FlClashSidebar.expandDuration,
    value: (widget.canExpandInline && widget.expanded) ? 1.0 : 0.0,
  );
  late final CurvedAnimation _inlineProgress = CurvedAnimation(
    parent: _inlineController,
    curve: Easing.standard,
    reverseCurve: Easing.standard.flipped,
  );

  late final AnimationController _overlayControllerAnim = AnimationController(
    vsync: this,
    duration: FlClashSidebar.expandDuration,
  );
  late final CurvedAnimation _overlayProgress = CurvedAnimation(
    parent: _overlayControllerAnim,
    curve: Easing.standard,
    reverseCurve: Easing.standard.flipped,
  );

  @override
  void didUpdateWidget(covariant FlClashSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final shouldBeInlineExpanded = widget.canExpandInline && widget.expanded;
    if (shouldBeInlineExpanded) {
      _inlineController.forward();
    } else {
      _inlineController.reverse();
    }
    if (widget.canExpandInline && _overlayController.isShowing) {
      _overlayControllerAnim.value = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) => _hideOverlayIfDone());
    }
  }

  void _handleToggle() {
    if (widget.canExpandInline) {
      widget.onToggleExpanded();
    } else if (_overlayControllerAnim.isForwardOrCompleted) {
      _closeOverlay();
    } else {
      _overlayController.show();
      _overlayControllerAnim.forward();
    }
  }

  void _closeOverlay() {
    _overlayControllerAnim.reverse().whenCompleteOrCancel(_hideOverlayIfDone);
  }

  void _hideOverlayIfDone() {
    if (mounted && _overlayControllerAnim.isDismissed) {
      _overlayController.hide();
    }
  }

  @override
  void dispose() {
    _inlineProgress.dispose();
    _inlineController.dispose();
    _overlayProgress.dispose();
    _overlayControllerAnim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = FlClashTheme.of(context);
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _overlayController,
      overlayChildBuilder: (context, info) {
        final anchor = MatrixUtils.transformRect(
          info.childPaintTransform,
          Offset.zero & info.childSize,
        );
        return _SidebarOverlayDrawer(
          anchor: anchor,
          progress: _overlayProgress,
          onDismiss: _closeOverlay,
          builder: (progress) => _SidebarPane(
            progress: progress,
            expanded: true,
            destinations: widget.destinations,
            selectedIndex: widget.selectedIndex,
            healthColor: widget.healthColor,
            healthLabel: widget.healthLabel,
            themeMode: widget.themeMode,
            onDestinationSelected: (index) {
              widget.onDestinationSelected(index);
              _closeOverlay();
            },
            onToggle: _closeOverlay,
            onCycleTheme: widget.onCycleTheme,
          ),
        );
      },
      child: ColoredBox(
        color: tokens.isPureBlack ? const Color(0xFF000000) : tokens.bg,
        child: AnimatedBuilder(
          animation: _inlineProgress,
          builder: (context, _) {
            return _SidebarPane(
              progress: _inlineProgress.value,
              expanded: widget.canExpandInline && widget.expanded,
              destinations: widget.destinations,
              selectedIndex: widget.selectedIndex,
              healthColor: widget.healthColor,
              healthLabel: widget.healthLabel,
              themeMode: widget.themeMode,
              onDestinationSelected: widget.onDestinationSelected,
              onToggle: _handleToggle,
              onCycleTheme: widget.onCycleTheme,
            );
          },
        ),
      ),
    );
  }
}

class _SidebarOverlayDrawer extends StatelessWidget {
  const _SidebarOverlayDrawer({
    required this.anchor,
    required this.progress,
    required this.onDismiss,
    required this.builder,
  });

  final Rect anchor;
  final Animation<double> progress;
  final VoidCallback onDismiss;
  final Widget Function(double progress) builder;

  @override
  Widget build(BuildContext context) {
    final tokens = FlClashTheme.of(context);
    return Stack(
      children: [
        Positioned.fill(
          child: AnimatedBuilder(
            animation: progress,
            builder: (context, _) {
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onDismiss,
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: 0.24 * progress.value),
                ),
              );
            },
          ),
        ),
        Positioned(
          left: anchor.left,
          top: anchor.top,
          height: anchor.height,
          child: Shortcuts(
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
            },
            child: Actions(
              actions: {
                DismissIntent: CallbackAction<DismissIntent>(
                  onInvoke: (_) {
                    onDismiss();
                    return null;
                  },
                ),
              },
              child: FocusScope(
                autofocus: true,
                child: Material(
                  color:
                      tokens.isPureBlack
                          ? const Color(0xFF0A0A0C)
                          : tokens.cardSurface,
                  elevation: 10,
                  shadowColor: Colors.black.withValues(alpha: 0.45),
                  shape: Border(right: BorderSide(color: tokens.border)),
                  child: AnimatedBuilder(
                    animation: progress,
                    builder: (_, _) => builder(progress.value),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SidebarPane extends StatelessWidget {
  const _SidebarPane({
    required this.progress,
    required this.expanded,
    required this.destinations,
    required this.selectedIndex,
    required this.healthColor,
    required this.healthLabel,
    required this.themeMode,
    required this.onDestinationSelected,
    required this.onToggle,
    required this.onCycleTheme,
  });

  static const double _sideInset = 10.0;
  static const double _itemHeight = 42.0;
  static const double _itemGap = 4.0;
  static const double _iconSize = 21.0;
  static const double _labelGap = 12.0;

  final double progress;
  final bool expanded;
  final List<FlClashSidebarDestination> destinations;
  final int selectedIndex;
  final Color healthColor;
  final String healthLabel;
  final ThemeModeOption themeMode;
  final ValueChanged<int> onDestinationSelected;
  final VoidCallback onToggle;
  final VoidCallback onCycleTheme;

  @override
  Widget build(BuildContext context) {
    final tokens = FlClashTheme.of(context);
    final scheme = Theme.of(context).colorScheme;

    // FlClash staggered opacity reveal: fade in after 40% expansion, fade out early on collapse.
    final labelOpacity = ((progress - 0.4) / 0.6).clamp(0.0, 1.0);
    final currentWidth = lerpDouble(
      FlClashSidebar.compactWidth,
      FlClashSidebar.expandedWidth,
      progress,
    )!;
    const itemCompactWidth = FlClashSidebar.compactWidth - _sideInset * 2;
    const iconInset = (itemCompactWidth - _iconSize) / 2;
    const expandedRowWidth = FlClashSidebar.expandedWidth - _sideInset * 2;

    final themeIcon = switch (themeMode) {
      ThemeModeOption.light => Icons.light_mode_rounded,
      ThemeModeOption.dark => Icons.dark_mode_rounded,
      ThemeModeOption.pureBlack => Icons.contrast_rounded,
    };

    return SizedBox(
      width: currentWidth,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 10),
          // Top brand + FlClash animated sidebar toggle
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: _sideInset),
            child: _SidebarActionTile(
              height: _itemHeight,
              tooltip: expanded ? '收起导航栏' : '展开导航栏',
              onTap: onToggle,
              child: _PinnedOverflowRow(
                rowWidth: expandedRowWidth,
                iconInset: iconInset,
                iconWidth: _iconSize,
                labelGap: _labelGap,
                labelOpacity: labelOpacity,
                leading: _SidebarToggleGlyph(
                  progress: progress,
                  color: tokens.fg,
                  accent: scheme.primary,
                ),
                label: 'State of Me',
                labelStyle: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: tokens.fg,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          // Destinations + FlClash elastic stretching selection indicator
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: _sideInset),
              child: Stack(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (int i = 0; i < destinations.length; i++) ...[
                        if (i > 0) const SizedBox(height: _itemGap),
                        _SidebarActionTile(
                          key: ValueKey('sidebar_dest_$i'),
                          height: _itemHeight,
                          selected: i == selectedIndex,
                          tooltip:
                              (expanded && progress >= 0.99)
                                  ? ''
                                  : destinations[i].label,
                          onTap: () => onDestinationSelected(i),
                          child: _PinnedOverflowRow(
                            rowWidth: expandedRowWidth,
                            iconInset: iconInset,
                            iconWidth: _iconSize,
                            labelGap: _labelGap,
                            labelOpacity: labelOpacity,
                            leading: Icon(
                              i == selectedIndex
                                  ? destinations[i].selectedIcon
                                  : destinations[i].icon,
                              size: _iconSize,
                              color:
                                  i == selectedIndex
                                      ? scheme.primary
                                      : tokens.fgMuted,
                            ),
                            label: destinations[i].label,
                            labelStyle: Theme.of(
                              context,
                            ).textTheme.bodyMedium?.copyWith(
                              color:
                                  i == selectedIndex
                                      ? tokens.fg
                                      : tokens.fgMuted,
                              fontWeight:
                                  i == selectedIndex
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (selectedIndex >= 0 && selectedIndex < destinations.length)
                    _ElasticSelectionIndicator(
                      color: scheme.primary,
                      index: selectedIndex,
                      stride: _itemHeight + _itemGap,
                    ),
                ],
              ),
            ),
          ),
          // Bottom status indicator & theme toggle (pinned at exact same iconInset)
          Padding(
            padding: const EdgeInsets.fromLTRB(_sideInset, 6, _sideInset, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Tooltip(
                  message: '同步状态：$healthLabel',
                  child: Container(
                    height: 36,
                    decoration: BoxDecoration(
                      color: tokens.cardSurfaceElevated.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: tokens.border,
                        width: tokens.borderWidth,
                      ),
                    ),
                    child: _PinnedOverflowRow(
                      rowWidth: expandedRowWidth,
                      iconInset: iconInset,
                      iconWidth: _iconSize,
                      labelGap: _labelGap,
                      labelOpacity: labelOpacity,
                      leading: SizedBox(
                        width: _iconSize,
                        height: _iconSize,
                        child: Center(
                          child: Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              color: healthColor,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: healthColor.withValues(alpha: 0.45),
                                  blurRadius: 6,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      label: healthLabel,
                      labelStyle: Theme.of(context).textTheme.labelMedium
                          ?.copyWith(
                            color: tokens.fgMuted,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                _SidebarActionTile(
                  height: 38,
                  tooltip: '主题：${themeMode.label}',
                  onTap: onCycleTheme,
                  child: _PinnedOverflowRow(
                    rowWidth: expandedRowWidth,
                    iconInset: iconInset,
                    iconWidth: _iconSize,
                    labelGap: _labelGap,
                    labelOpacity: labelOpacity,
                    leading: Icon(themeIcon, size: 19, color: tokens.fgMuted),
                    label: themeMode.label,
                    labelStyle: Theme.of(context).textTheme.labelMedium
                        ?.copyWith(
                          color: tokens.fgMuted,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarActionTile extends StatelessWidget {
  const _SidebarActionTile({
    super.key,
    required this.height,
    required this.tooltip,
    required this.onTap,
    required this.child,
    this.selected = false,
  });

  final double height;
  final String tooltip;
  final VoidCallback onTap;
  final Widget child;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fill =
        selected
            ? scheme.onSurface.withValues(alpha: 0.08)
            : Colors.transparent;
    final content = Material(
      color: fill,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        hoverColor: scheme.onSurface.withValues(alpha: 0.05),
        splashColor: scheme.onSurface.withValues(alpha: 0.08),
        child: SizedBox(height: height, child: child),
      ),
    );
    if (tooltip.isEmpty) return content;
    return Tooltip(message: tooltip, child: content);
  }
}

/// Lays out at full expanded width inside a [ClipRect] + [OverflowBox],
/// pinning the leading icon at [iconInset] and fading the label smoothly.
class _PinnedOverflowRow extends StatelessWidget {
  const _PinnedOverflowRow({
    required this.rowWidth,
    required this.iconInset,
    required this.iconWidth,
    required this.labelGap,
    required this.labelOpacity,
    required this.leading,
    required this.label,
    required this.labelStyle,
  });

  final double rowWidth;
  final double iconInset;
  final double iconWidth;
  final double labelGap;
  final double labelOpacity;
  final Widget leading;
  final String label;
  final TextStyle? labelStyle;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: OverflowBox(
        alignment: AlignmentDirectional.centerStart,
        minWidth: rowWidth,
        maxWidth: rowWidth,
        child: Row(
          children: [
            SizedBox(width: iconInset),
            SizedBox(width: iconWidth, child: Center(child: leading)),
            SizedBox(width: labelGap),
            Expanded(
              child: Opacity(
                opacity: labelOpacity,
                alwaysIncludeSemantics: true,
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: labelStyle,
                ),
              ),
            ),
            SizedBox(width: labelGap),
          ],
        ),
      ),
    );
  }
}

/// FlClash-style morphing sidebar panel glyph driven continuously by [progress].
class _SidebarToggleGlyph extends StatelessWidget {
  const _SidebarToggleGlyph({
    required this.progress,
    required this.color,
    required this.accent,
  });

  final double progress;
  final Color color;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 20,
      height: 20,
      child: CustomPaint(
        painter: _SidebarGlyphPainter(
          progress: progress,
          color: color,
          accent: accent,
        ),
      ),
    );
  }
}

class _SidebarGlyphPainter extends CustomPainter {
  _SidebarGlyphPainter({
    required this.progress,
    required this.color,
    required this.accent,
  });

  final double progress;
  final Color color;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final outer = RRect.fromRectAndRadius(
      Rect.fromLTWH(1.5, 2.5, size.width - 3, size.height - 5),
      const Radius.circular(4),
    );
    final dividerX = lerpDouble(6.8, 9.2, progress)!;

    // Subtle tinted left sidebar pane inside the glyph
    canvas.save();
    canvas.clipRRect(outer);
    final fillPaint =
        Paint()
          ..color = accent.withValues(alpha: lerpDouble(0.16, 0.34, progress)!);
    canvas.drawRect(
      Rect.fromLTWH(1.5, 2.5, dividerX - 1.5, size.height - 5),
      fillPaint,
    );
    canvas.restore();

    final stroke =
        Paint()
          ..color = color.withValues(alpha: 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6;
    canvas.drawRRect(outer, stroke);
    canvas.drawLine(
      Offset(dividerX, 2.5),
      Offset(dividerX, size.height - 2.5),
      stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _SidebarGlyphPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.accent != accent;
  }
}

/// FlClash elastic stretching vertical selection indicator (`320ms`):
/// leading edge advances in `0..60%` (`easeOutCubic`) while trailing edge
/// catches up in `35..100%` (`easeInOutCubic`).
class _ElasticSelectionIndicator extends StatefulWidget {
  const _ElasticSelectionIndicator({
    required this.color,
    required this.index,
    required this.stride,
  });

  static const double _width = 3.0;
  static const double _height = 18.0;

  final Color color;
  final int index;
  final double stride;

  @override
  State<_ElasticSelectionIndicator> createState() =>
      _ElasticSelectionIndicatorState();
}

class _ElasticSelectionIndicatorState extends State<_ElasticSelectionIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: FlClashSidebar.indicatorDuration,
    value: 1.0,
  );
  late int _fromIndex = widget.index;

  @override
  void didUpdateWidget(covariant _ElasticSelectionIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      _fromIndex = oldWidget.index;
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double _topOf(int idx) =>
      idx * widget.stride +
      (widget.stride - 4.0 - _ElasticSelectionIndicator._height) / 2;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final t = _controller.value;
        final from = _topOf(_fromIndex);
        final to = _topOf(widget.index);
        final lead = Curves.easeOutCubic.transform(math.min(1.0, t / 0.6));
        final trail = Curves.easeInOutCubic.transform(
          math.max(0.0, (t - 0.35) / 0.65),
        );
        final (top, bottom) =
            to >= from
                ? (lerpDouble(from, to, trail)!, lerpDouble(from, to, lead)!)
                : (lerpDouble(from, to, lead)!, lerpDouble(from, to, trail)!);
        return PositionedDirectional(
          start: 0,
          top: top,
          width: _ElasticSelectionIndicator._width,
          height: bottom - top + _ElasticSelectionIndicator._height,
          child: child!,
        );
      },
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: widget.color,
            borderRadius: BorderRadius.circular(999),
          ),
        ),
      ),
    );
  }
}
