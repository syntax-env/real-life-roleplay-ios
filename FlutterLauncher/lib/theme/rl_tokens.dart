import 'package:material_ui/material_ui.dart';

/// Design tokens for the Real Life Roleplay Frosted Glass Launcher (Newthings / Apple style).
abstract final class RLTokens {
  // Surfaces
  static const Color bgBase = Color(0xFF060A13);
  static const Color glassDark = Color(0x8C0B111E);
  static const Color glassLight = Color(0x26FFFFFF);
  static const Color glassInner = Color(0x3D000000);

  // Borders & Specular Highlights
  static const Color borderSubtle = Color(0x29FFFFFF);
  static const Color borderBright = Color(0x4DFFFFFF);

  // Accents
  static const Color accentCyan = Color(0xFF38BDF8);
  static const Color accentEmerald = Color(0xFF22C55E);
  static const Color accentAmber = Color(0xFFF59E0B);
  static const Color accentDanger = Color(0xFFF87171);

  // Text
  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textSecondary = Color(0xB8FFFFFF);
  static const Color textMuted = Color(0x7AFFFFFF);
  static const Color textOnLight = Color(0xFF0A0E17);

  // Radii
  static const double radiusSm = 10;
  static const double radiusMd = 14;
  static const double radiusLg = 20;
  static const double radiusPill = 999;

  // Motion
  static const Duration fast = Duration(milliseconds: 160);
  static const Duration smooth = Duration(milliseconds: 240);
}
