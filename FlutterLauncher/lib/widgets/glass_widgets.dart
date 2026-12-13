import 'dart:ui';
import 'package:material_ui/material_ui.dart';
import '../theme/rl_tokens.dart';

/// Sharp, high-contrast frosted obsidian panel for AAA Console UI.
class EditorialPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final Color? color;
  final Color? borderColor;

  const EditorialPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.borderRadius = RLTokens.radiusLg,
    this.color,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: color ?? RLTokens.surfaceCard,
            borderRadius: BorderRadius.circular(borderRadius),
            border: Border.all(
              color: borderColor ?? RLTokens.borderSubtle,
              width: 1.0,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Tactile press-scale wrapper.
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
        duration: const Duration(milliseconds: 100),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

class RailNavItem {
  final String label;
  final IconData icon;
  final bool hasAlertDot;

  const RailNavItem({
    required this.label,
    required this.icon,
    this.hasAlertDot = false,
  });
}

/// AAA Console Vertical Left Navigation Rail.
class ConsoleSidebarRail extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final List<RailNavItem> items;
  final VoidCallback onDiscordTap;

  const ConsoleSidebarRail({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
    required this.items,
    required this.onDiscordTap,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          width: 74,
          decoration: const BoxDecoration(
            color: RLTokens.railBg,
            border: Border(
              right: BorderSide(color: RLTokens.borderSubtle, width: 1),
            ),
          ),
          child: Column(
            children: [
              const SizedBox(height: 14),
              // RL Brand Monogram
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [RLTokens.accentGold, RLTokens.accentCoral],
                  ),
                  borderRadius: BorderRadius.circular(11),
                  boxShadow: [
                    BoxShadow(
                      color: RLTokens.accentCoral.withValues(alpha: 0.42),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                alignment: Alignment.center,
                child: const Text(
                  'RL',
                  style: TextStyle(
                    color: RLTokens.textOnLight,
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.6,
                  ),
                ),
              ),

              const Spacer(),

              // Navigation Icons
              ...List.generate(items.length, (i) {
                final item = items[i];
                final active = i == selectedIndex;
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: GestureDetector(
                    onTap: () => onSelected(i),
                    behavior: HitTestBehavior.opaque,
                    child: SizedBox(
                      width: 74,
                      height: 52,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          // Left glowing active accent bar
                          Positioned(
                            left: 0,
                            child: AnimatedContainer(
                              duration: RLTokens.smooth,
                              curve: Curves.easeOutCubic,
                              width: active ? 3.5 : 0,
                              height: active ? 28 : 0,
                              decoration: const BoxDecoration(
                                color: RLTokens.accentGold,
                                borderRadius: BorderRadius.horizontal(
                                  right: Radius.circular(4),
                                ),
                              ),
                            ),
                          ),
                          // Icon + Micro-label
                          AnimatedContainer(
                            duration: RLTokens.fast,
                            width: 52,
                            height: 46,
                            decoration: BoxDecoration(
                              color: active ? const Color(0x1FFFFFFF) : Colors.transparent,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    Icon(
                                      item.icon,
                                      size: 20,
                                      color: active ? Colors.white : RLTokens.textMuted,
                                    ),
                                    if (item.hasAlertDot)
                                      Positioned(
                                        top: -2,
                                        right: -4,
                                        child: Container(
                                          width: 7,
                                          height: 7,
                                          decoration: const BoxDecoration(
                                            color: RLTokens.accentDanger,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  item.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 8.5,
                                    fontWeight: active ? FontWeight.w900 : FontWeight.w700,
                                    letterSpacing: 0.7,
                                    color: active ? Colors.white : RLTokens.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),

              const Spacer(),

              // Bottom Discord Shortcut
              ScaleTap(
                onTap: onDiscordTap,
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: const Color(0x14FFFFFF),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: RLTokens.borderSubtle),
                  ),
                  alignment: Alignment.center,
                  child: const Icon(Icons.forum_rounded, color: RLTokens.textSecondary, size: 18),
                ),
              ),
              const SizedBox(height: 14),
            ],
          ),
        ),
      ),
    );
  }
}

/// Editorial segmented selector for FPS / Graphics.
class EditorialSegmented<T> extends StatelessWidget {
  final List<T> options;
  final T selected;
  final String Function(T) labelBuilder;
  final ValueChanged<T> onChanged;

  const EditorialSegmented({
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
        color: RLTokens.surfaceInset,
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
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: active ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                ),
                alignment: Alignment.center,
                child: Text(
                  labelBuilder(opt),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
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
