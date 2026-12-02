import 'dart:io';
import 'package:flutter/material.dart';
import '../overlay/chat_overlay.dart';
import '../overlay/dialog_modal.dart';
import '../overlay/hud_overlay.dart';
import '../services/samp_controller.dart';

class GameOverlayScreen extends StatelessWidget {
  const GameOverlayScreen({
    super.key,
    required this.controller,
    required this.serverTitle,
  });

  final SampController controller;
  final String serverTitle;

  @override
  Widget build(BuildContext context) {
    // On iOS GTA-host, keep Scaffold transparent so GTA:SA 3D renders underneath the Flutter overlay.
    final bool transparentHost = Platform.isIOS;
    return Scaffold(
      backgroundColor: transparentHost ? Colors.transparent : const Color(0xFF070B14),
      body: SafeArea(
        child: AnimatedBuilder(
          animation: controller,
          builder: (context, _) {
            return Stack(
              children: [
                if (!transparentHost)
                  Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          serverTitle.toUpperCase(),
                          style: const TextStyle(color: Colors.white24, fontSize: 24, fontWeight: FontWeight.w900),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          controller.statusMessage,
                          style: const TextStyle(color: Colors.white60, fontSize: 13),
                        ),
                      ],
                    ),
                  ),

                Positioned(
                  left: 12,
                  top: 10,
                  child: ChatOverlay(
                    lines: controller.chatLines,
                    onSend: controller.sendChatOrCommand,
                  ),
                ),

                Positioned(
                  right: 12,
                  top: 10,
                  child: HudOverlay(
                    hud: controller.hud,
                    ping: controller.ping,
                    remotePlayers: controller.remotePlayers,
                    vehicles: controller.vehicles,
                    showPassengerButton: controller.showPassengerButton,
                    showLockButton: controller.showLockButton,
                    onToggleScoreboard: controller.toggleScoreboard,
                    onToggleLock: controller.toggleVehicleLock,
                    onEnterPassenger: controller.enterAsPassenger,
                    onDisconnect: () {
                      controller.disconnect();
                      Navigator.of(context).pop();
                    },
                  ),
                ),

                if (controller.showScoreboard)
                  Center(
                    child: Container(
                      width: 380,
                      height: 260,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xEE0F1523),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('PLAYERS ONLINE', style: TextStyle(fontWeight: FontWeight.bold)),
                              IconButton(
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: controller.toggleScoreboard,
                              ),
                            ],
                          ),
                          Expanded(
                            child: ListView.builder(
                              itemCount: controller.scoreboard.length,
                              itemBuilder: (_, i) {
                                final p = controller.scoreboard[i];
                                return ListTile(
                                  dense: true,
                                  leading: Text('#${p.id}'),
                                  title: Text(p.name),
                                  trailing: Text('Lvl ${p.score} • ${p.ping}ms'),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                if (controller.activeDialog != null)
                  Positioned.fill(
                    child: SampDialogModal(
                      dialog: controller.activeDialog!,
                      onRespond: ({required buttonId, listItem = -1, input = ''}) {
                        controller.respondDialog(
                          buttonId: buttonId,
                          listItem: listItem,
                          input: input,
                        );
                      },
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
