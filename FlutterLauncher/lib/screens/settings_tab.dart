import 'package:material_ui/material_ui.dart';
import '../bridge/launcher_bridge.dart';
import '../theme/rl_tokens.dart';
import '../widgets/crash_log_modal.dart';
import '../widgets/glass_widgets.dart';

class SettingsTab extends StatefulWidget {
  final LauncherState state;

  const SettingsTab({super.key, required this.state});

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  late final TextEditingController _serverCtrl;
  static const List<int> _fpsOptions = [30, 60, 90, 120];
  static const List<String> _qualityOptions = ['Low', 'Med', 'High', 'Ultra'];

  @override
  void initState() {
    super.initState();
    _serverCtrl = TextEditingController(
      text: '${widget.state.serverHost}:${widget.state.serverPort}',
    );
  }

  @override
  void dispose() {
    _serverCtrl.dispose();
    super.dispose();
  }

  void _applyServerAddress() {
    final raw = _serverCtrl.text.trim();
    if (raw.isEmpty) return;
    final parts = raw.split(':');
    final host = parts[0].trim();
    final port = parts.length > 1 ? (int.tryParse(parts[1].trim()) ?? 7777) : 7777;
    if (host.isNotEmpty) {
      LauncherBridge.instance.saveSettings(serverHost: host, serverPort: port);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    final normQuality = st.graphicsQuality == 'Medium' ? 'Med' : st.graphicsQuality;

    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 10, 22, 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Left Column: Gameplay & Display
          Expanded(
            child: GlassPanel(
              padding: const EdgeInsets.all(15),
              borderRadius: RLTokens.radiusLg,
              borderColor: RLTokens.borderBright,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'GAMEPLAY & DISPLAY',
                      style: TextStyle(
                        color: RLTokens.accentCyan,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.3,
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Server Address
                    const Text(
                      'Server Address',
                      style: TextStyle(color: RLTokens.textSecondary, fontSize: 11, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _serverCtrl,
                            onSubmitted: (_) => _applyServerAddress(),
                            style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
                            decoration: InputDecoration(
                              isDense: true,
                              filled: true,
                              fillColor: RLTokens.glassInner,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: RLTokens.borderSubtle),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: RLTokens.borderSubtle),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: RLTokens.accentCyan),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 7),
                        ScaleTap(
                          onTap: _applyServerAddress,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Text(
                              'APPLY',
                              style: TextStyle(
                                color: RLTokens.textOnLight,
                                fontSize: 11,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // FPS Limit Segmented Control
                    const Text(
                      'Frame Rate Limit',
                      style: TextStyle(color: RLTokens.textSecondary, fontSize: 11, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    GlassSegmentedControl<int>(
                      options: _fpsOptions,
                      selected: _fpsOptions.contains(st.fpsLimit) ? st.fpsLimit : 60,
                      labelBuilder: (v) => '$v FPS',
                      onChanged: (v) => LauncherBridge.instance.saveSettings(fpsLimit: v),
                    ),
                    const SizedBox(height: 12),

                    // Graphics Preset Segmented Control
                    const Text(
                      'Graphics Quality',
                      style: TextStyle(color: RLTokens.textSecondary, fontSize: 11, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    GlassSegmentedControl<String>(
                      options: _qualityOptions,
                      selected: _qualityOptions.contains(normQuality) ? normQuality : 'High',
                      labelBuilder: (v) => v,
                      onChanged: (v) => LauncherBridge.instance.saveSettings(
                        graphicsQuality: v == 'Med' ? 'Medium' : v,
                      ),
                    ),
                    const SizedBox(height: 8),

                    // SampVoice Row
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text(
                        'SampVoice Audio',
                        style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        st.micPermissionGranted
                            ? 'Microphone granted (48 kHz Opus)'
                            : 'Tap to grant microphone permission',
                        style: TextStyle(
                          color: st.micPermissionGranted ? RLTokens.accentEmerald : RLTokens.accentAmber,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      value: st.voiceEnabled,
                      activeThumbColor: RLTokens.accentCyan,
                      onChanged: (v) {
                        LauncherBridge.instance.saveSettings(voiceEnabled: v);
                        if (v && !st.micPermissionGranted) {
                          LauncherBridge.instance.requestMicPermission();
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),

          const SizedBox(width: 14),

          // Right Column: Game Data & Client
          Expanded(
            child: GlassPanel(
              padding: const EdgeInsets.all(15),
              borderRadius: RLTokens.radiusLg,
              borderColor: RLTokens.borderBright,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'GAME DATA & SYSTEM',
                    style: TextStyle(
                      color: RLTokens.accentCyan,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.3,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: RLTokens.glassInner,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: RLTokens.borderSubtle),
                    ),
                    child: Column(
                      children: [
                        _InfoRow(label: 'Client Version', value: 'v${st.appVersion}'),
                        const Divider(height: 12, color: RLTokens.borderSubtle),
                        _InfoRow(label: 'Platform', value: st.platform.toUpperCase()),
                        const Divider(height: 12, color: RLTokens.borderSubtle),
                        _InfoRow(
                          label: 'Data Integrity',
                          value: st.dataReady ? 'Verified' : 'Sync Needed',
                          valueColor: st.dataReady ? RLTokens.accentEmerald : RLTokens.accentAmber,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  ScaleTap(
                    onTap: st.isSyncing ? null : () => LauncherBridge.instance.syncGameData(),
                    child: Container(
                      height: 42,
                      decoration: BoxDecoration(
                        color: st.isSyncing ? const Color(0x66FFFFFF) : Colors.white,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: const [
                          Icon(Icons.verified_rounded, color: RLTokens.textOnLight, size: 17),
                          SizedBox(width: 7),
                          Text(
                            'VERIFY / REPAIR GAME DATA',
                            style: TextStyle(
                              color: RLTokens.textOnLight,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.6,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ScaleTap(
                    onTap: () => LauncherBridge.instance.clearCache(),
                    child: Container(
                      height: 40,
                      decoration: BoxDecoration(
                        color: const Color(0x1FF87171),
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: const Color(0x55F87171)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: const [
                          Icon(Icons.cleaning_services_rounded, color: RLTokens.accentDanger, size: 15),
                          SizedBox(width: 7),
                          Text(
                            'CLEAR DOWNLOAD CACHE',
                            style: TextStyle(
                              color: RLTokens.accentDanger,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Spacer(),
                  Row(
                    children: [
                      Expanded(
                        child: TextButton.icon(
                          onPressed: () => showCrashLogModal(context),
                          icon: Icon(
                            Icons.bug_report_rounded,
                            size: 15,
                            color: st.hasCrashLog ? RLTokens.accentDanger : RLTokens.accentAmber,
                          ),
                          label: Text(
                            st.hasCrashLog ? 'CRASH LOG •' : 'CRASH LOG',
                            style: TextStyle(
                              color: st.hasCrashLog ? RLTokens.accentDanger : Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: TextButton.icon(
                          onPressed: () => LauncherBridge.instance.openUrl('https://discord.gg/realliferoleplay'),
                          icon: const Icon(Icons.forum_rounded, size: 15, color: RLTokens.accentCyan),
                          label: const Text('DISCORD', style: TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800)),
                        ),
                      ),
                      Expanded(
                        child: TextButton.icon(
                          onPressed: () => LauncherBridge.instance.requestMicPermission(),
                          icon: const Icon(Icons.mic_rounded, size: 15, color: RLTokens.accentEmerald),
                          label: const Text('MIC', style: TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;

  const _InfoRow({required this.label, required this.value, this.valueColor});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(color: RLTokens.textMuted, fontSize: 11.5, fontWeight: FontWeight.w600)),
        Text(
          value,
          style: TextStyle(
            color: valueColor ?? Colors.white,
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}
