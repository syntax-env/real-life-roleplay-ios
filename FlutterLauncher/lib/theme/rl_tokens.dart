import 'package:material_ui/material_ui.dart';

/// AAA Console / GTA VI Editorial design tokens for Real Life Roleplay Launcher.
abstract final class RLTokens {
  // Deep obsidian & editorial surfaces
  static const Color bgBase = Color(0xFF07080D);
  static const Color railBg = Color(0xCC090B12);
  static const Color surfaceCard = Color(0xB80D101A);
  static const Color surfaceElevated = Color(0xD9121624);
  static const Color surfaceInset = Color(0x66040509);

  // Borders
  static const Color borderSubtle = Color(0x1FFFFFFF);
  static const Color borderMedium = Color(0x38FFFFFF);
  static const Color borderActive = Color(0x99FFFFFF);

  // GTA VI Editorial Sunset-Gold / Coral + Crisp Status Accents
  static const Color accentGold = Color(0xFFFFB020);
  static const Color accentCoral = Color(0xFFFF6B4A);
  static const Color accentCyan = Color(0xFF38BDF8);
  static const Color accentEmerald = Color(0xFF22C55E);
  static const Color accentDanger = Color(0xFFEF4444);

  // Typography
  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textSecondary = Color(0xC2FFFFFF);
  static const Color textMuted = Color(0x75FFFFFF);
  static const Color textOnLight = Color(0xFF080A10);

  // Geometry
  static const double radiusSm = 8;
  static const double radiusMd = 12;
  static const double radiusLg = 16;
  static const double radiusPill = 999;

  // Motion
  static const Duration fast = Duration(milliseconds: 140);
  static const Duration smooth = Duration(milliseconds: 240);
}
