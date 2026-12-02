import 'package:flutter/material.dart';
import '../models/samp_models.dart';

class HudOverlay extends StatelessWidget {
  const HudOverlay({
    super.key,
    required this.hud,
    required this.ping,
    required this.remotePlayers,
    required this.vehicles,
    required this.showPassengerButton,
    required this.showLockButton,
    required this.onToggleScoreboard,
    required this.onToggleLock,
    required this.onEnterPassenger,
    required this.onDisconnect,
  });

  final HudState hud;
  final int ping;
  final int remotePlayers;
  final int vehicles;
  final bool showPassengerButton;
  final bool showLockButton;
  final VoidCallback onToggleScoreboard;
  final VoidCallback onToggleLock;
  final VoidCallback onEnterPassenger;
  final VoidCallback onDisconnect;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.55),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '\$${hud.money}',
            style: const TextStyle(
              color: Color(0xFF4ADE80),
              fontSize: 18,
              fontWeight: FontWeight.w900,
              fontFamily: 'monospace',
            ),
          ),
          const SizedBox(height: 6),
          _bar('HP', hud.hp / 100.0, const Color(0xFFEF4444)),
          const SizedBox(height: 4),
          _bar('AR', hud.armour / 100.0, const Color(0xFF60A5FA)),
          const SizedBox(height: 4),
          _bar('FD', hud.hunger / 100.0, const Color(0xFFF59E0B)),
          const SizedBox(height: 6),
          Text(
            'Ping ${ping}ms • Peds $remotePlayers • Veh $vehicles',
            style: const TextStyle(color: Colors.white70, fontSize: 11),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            children: [
              _chip('TAB', onToggleScoreboard),
              if (showLockButton) _chip('LOCK', onToggleLock),
              if (showPassengerButton) _chip('G', onEnterPassenger),
              _chip('EXIT', onDisconnect, danger: true),
            ],
          ),
        ],
      ),
    );
  }

  Widget _bar(String label, double value, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 24,
          child: Text(label, style: const TextStyle(color: Colors.white70, fontSize: 10, fontWeight: FontWeight.bold)),
        ),
        SizedBox(
          width: 110,
          height: 8,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: value.clamp(0.0, 1.0),
              color: color,
              backgroundColor: Colors.white12,
            ),
          ),
        ),
      ],
    );
  }

  Widget _chip(String text, VoidCallback onTap, {bool danger = false}) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: danger ? const Color(0xCCDC2626) : const Color(0xCC1E3A8A),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
      ),
    );
  }
}
