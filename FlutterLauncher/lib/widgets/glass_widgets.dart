import 'dart:ui';
import 'package:material_ui/material_ui.dart';
import '../theme/rl_tokens.dart';

/// Ultra-clean Apple / Newthings frosted glass surface with specular top rim.
class GlassPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final double blurSigma;
  final Color? tint;
  final Color? borderColor;

  const GlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.borderRadius = RLTokens.radiusLg,
    this.blurSigma = 22,
    this.tint,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(borderRadius),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                (tint ?? RLTokens.glassDark).withValues(alpha: 0.72),
                (tint ?? RLTokens.glassDark).withValues(alpha: 0.56),
              ],
            ),
            border: Border.all(
              color: borderColor ?? RLTokens.borderSubtle,
              width: 1.0,
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x44000000),
                blurRadius: 24,
                offset: Offset(0, 10),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Subtle tactile press-scale micro-interaction wrapper.
class ScaleTap extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;

  const ScaleTap({super.key, required this.child, this.onTap});

  @override
  State<ScaleTap> createState() => _ScaleTapState();
}

class _ScaleTapState extends State<ScaleTap> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap == null ? null : (_) => setState(() => _pressed = true),
      onTapUp: widget.onTap == null
          ? null
          : (_) {
              setState(() => _pressed = false);
              widget.onTap?.call();
            },
      onTapCancel: () => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed ? 0.96 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

class TabItemSpec {
  final String label;
  final IconData icon;

  const TabItemSpec(this.label, this.icon);
}

/// Floating frosted glass pill tab bar with crisp active white capsule.
class GlassTopTabBar extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final List<TabItemSpec> tabs;

  const GlassTopTabBar({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
    this.tabs = const [
      TabItemSpec('PLAY', Icons.play_arrow_rounded),
      TabItemSpec('SHOP', Icons.storefront_rounded),
      TabItemSpec('SETTINGS', Icons.tune_rounded),
    ],
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(RLTokens.radiusPill),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: const Color(0x7A0B111E),
            borderRadius: BorderRadius.circular(RLTokens.radiusPill),
            border: Border.all(color: RLTokens.borderBright, width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(tabs.length, (i) {
              final active = i == selectedIndex;
              final item = tabs[i];
              return GestureDetector(
                onTap: () => onSelected(i),
                behavior: HitTestBehavior.opaque,
                child: AnimatedContainer(
                  duration: RLTokens.smooth,
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                  decoration: BoxDecoration(
                    color: active ? Colors.white : Colors.transparent,
                    borderRadius: BorderRadius.circular(RLTokens.radiusPill),
                    boxShadow: active
                        ? const [
                            BoxShadow(
                              color: Color(0x44FFFFFF),
                              blurRadius: 12,
                              offset: Offset(0, 2),
                            ),
                          ]
                        : null,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        item.icon,
                        size: 14,
                        color: active ? RLTokens.textOnLight : RLTokens.textSecondary,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        item.label,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.0,
                          color: active ? RLTokens.textOnLight : RLTokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}

/// Compact frosted status pill with glowing live indicator dot.
class StatusDotBadge extends StatelessWidget {
  final bool online;
  final String label;

  const StatusDotBadge({
    super.key,
    required this.online,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    final dotColor = online ? RLTokens.accentEmerald : RLTokens.accentAmber;
    return ClipRRect(
      borderRadius: BorderRadius.circular(RLTokens.radiusPill),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0x800B111E),
            borderRadius: BorderRadius.circular(RLTokens.radiusPill),
            border: Border.all(color: dotColor.withValues(alpha: 0.42), width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(color: dotColor.withValues(alpha: 0.8), blurRadius: 8),
                  ],
                ),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    letterSpacing: 0.3,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Frosted pill segmented selector (for FPS, Graphics, etc.)
class GlassSegmentedControl<T> extends StatelessWidget {
  final List<T> options;
  final T selected;
  final String Function(T) labelBuilder;
  final ValueChanged<T> onChanged;

  const GlassSegmentedControl({
    super.key,
    required this.options,
    required this.selected,
    required this.labelBuilder,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: RLTokens.glassInner,
        borderRadius: BorderRadius.circular(RLTokens.radiusSm),
        border: Border.all(color: RLTokens.borderSubtle),
      ),
      child: Row(
        children: options.map((opt) {
          final active = opt == selected;
          return Expanded(
            child: GestureDetector(
              onTap: () => onChanged(opt),
              behavior: HitTestBehavior.opaque,
              child: AnimatedContainer(
                duration: RLTokens.fast,
                curve: Curves.easeOut,
                padding: const EdgeInsets.symmetric(vertical: 7),
                decoration: BoxDecoration(
                  color: active ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(7),
                ),
                alignment: Alignment.center,
                child: Text(
                  labelBuilder(opt),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: active ? RLTokens.textOnLight : RLTokens.textSecondary,
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}
