import 'package:flutter/material.dart';

class ServerInfo {
  const ServerInfo({
    required this.id,
    required this.name,
    required this.ip,
    required this.port,
    required this.mode,
    required this.online,
    required this.players,
    required this.maxPlayers,
    required this.ping,
  });

  final String id;
  final String name;
  final String ip;
  final int port;
  final String mode;
  final bool online;
  final int players;
  final int maxPlayers;
  final int ping;

  static const fallback = ServerInfo(
    id: 'real-life-rp',
    name: 'Real Life Roleplay',
    ip: '192.168.100.210',
    port: 7777,
    mode: 'Real Life Roleplay',
    online: false,
    players: 0,
    maxPlayers: 120,
    ping: 0,
  );

  factory ServerInfo.fromJson(Map<String, dynamic> json) {
    return ServerInfo(
      id: (json['id'] ?? '${json['ip']}:${json['port']}').toString(),
      name: (json['hostname'] ?? json['name'] ?? 'Real Life Roleplay').toString(),
      ip: (json['ip'] ?? json['host'] ?? '192.168.100.210').toString(),
      port: (json['port'] is int) ? json['port'] as int : int.tryParse('${json['port']}') ?? 7777,
      mode: (json['gamemode'] ?? json['mode'] ?? 'SA-MP / open.mp').toString(),
      online: json['online'] == true,
      players: (json['players'] as num?)?.toInt() ?? 0,
      maxPlayers: (json['maxplayers'] as num?)?.toInt() ?? 120,
      ping: (json['ping'] as num?)?.toInt() ?? 0,
    );
  }
}

class ManifestFile {
  const ManifestFile({
    required this.path,
    required this.url,
    required this.size,
    required this.sha256,
  });

  final String path;
  final String url;
  final int size;
  final String sha256;

  factory ManifestFile.fromJson(Map<String, dynamic> json) {
    return ManifestFile(
      path: (json['path'] ?? json['file'] ?? '').toString(),
      url: (json['url'] ?? json['data_url'] ?? '').toString(),
      size: (json['size'] as num?)?.toInt() ?? 0,
      sha256: (json['sha256'] ?? '').toString().toLowerCase(),
    );
  }
}

class ChatLine {
  const ChatLine({required this.rgba, required this.text});
  final int rgba;
  final String text;
}

class SampDialogData {
  const SampDialogData({
    required this.id,
    required this.style,
    required this.title,
    required this.info,
    required this.button1,
    required this.button2,
  });

  final int id;
  final int style; // 0=MSGBOX, 1=INPUT, 2=LIST, 3=PASSWORD, 4=TABLIST, 5=TABLIST_HEADERS
  final String title;
  final String info;
  final String button1;
  final String button2;
}

class HudState {
  const HudState({
    this.visible = false,
    this.hp = 100,
    this.armour = 0,
    this.hunger = 100,
    this.money = 0,
    this.weaponId = 0,
    this.ammo = 0,
  });

  final bool visible;
  final int hp;
  final int armour;
  final int hunger;
  final int money;
  final int weaponId;
  final int ammo;
}

class ScoreboardEntry {
  const ScoreboardEntry({
    required this.id,
    required this.name,
    required this.score,
    required this.ping,
    required this.rgba,
  });

  final int id;
  final String name;
  final int score;
  final int ping;
  final int rgba;
}

Color colorFromSampRgba(int rgba) {
  final r = (rgba >> 24) & 0xFF;
  final g = (rgba >> 16) & 0xFF;
  final b = (rgba >> 8) & 0xFF;
  final a = rgba & 0xFF;
  return Color.fromARGB(a < 38 ? 255 : a, r, g, b);
}

final _hexColorRegex = RegExp(r'\{([0-9A-Fa-f]{6})\}');

/// Converts SA-MP inline `{RRGGBB}` tags into styled Flutter TextSpans.
List<TextSpan> parseSampColorSpans(
  String text, {
  Color defaultColor = Colors.white,
  TextStyle? baseStyle,
}) {
  final spans = <TextSpan>[];
  var currentColor = defaultColor;
  var cursor = 0;

  for (final match in _hexColorRegex.allMatches(text)) {
    if (match.start > cursor) {
      spans.add(TextSpan(
        text: text.substring(cursor, match.start),
        style: (baseStyle ?? const TextStyle()).copyWith(color: currentColor),
      ));
    }
    final rgb = int.parse(match.group(1)!, radix: 16);
    currentColor = Color(0xFF000000 | rgb);
    cursor = match.end;
  }

  if (cursor < text.length) {
    spans.add(TextSpan(
      text: text.substring(cursor),
      style: (baseStyle ?? const TextStyle()).copyWith(color: currentColor),
    ));
  }
  return spans;
}

String stripSampColors(String text) => text.replaceAll(_hexColorRegex, '');
