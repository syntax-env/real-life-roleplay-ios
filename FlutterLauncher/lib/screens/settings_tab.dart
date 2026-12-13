import 'package:material_ui/material_ui.dart';
import '../bridge/launcher_bridge.dart';
import '../theme/rl_tokens.dart';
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
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'CLIENT CONFIGURATION',
            style: TextStyle(
              color: RLTokens.accentGold,
              fontSize: 10,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.8,
            ),
          ),
          const SizedBox(height: 2),
          const Text(
            'SETTINGS',
            style: TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 14),

          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Left: Performance & Audio
                Expanded(
                  child: EditorialPanel(
                    padding: const EdgeInsets.all(16),
                    borderRadius: RLTokens.radiusMd,
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'SERVER ENDPOINT',
                            style: TextStyle(
                              color: RLTokens.textMuted,
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.2,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _serverCtrl,
                                  onSubmitted: (_) => _applyServerAddress(),
                                  style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    filled: true,
                                    fillColor: RLTokens.surfaceInset,
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(RLTokens.radiusSm),
                                      borderSide: const BorderSide(color: RLTokens.borderSubtle),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(RLTokens.radiusSm),
                                      borderSide: const BorderSide(color: RLTokens.borderSubtle),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(RLTokens.radiusSm),
                                      borderSide: const BorderSide(color: RLTokens.accentGold),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              ScaleTap(
                                onTap: _applyServerAddress,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(RLTokens.radiusSm),
                                  ),
                                  child: const Text(
                                    'SET',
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
                          const SizedBox(height: 14),

                          const Text(
                            'FRAME RATE LIMIT',
                            style: TextStyle(
                              color: RLTokens.textMuted,
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.2,
                            ),
                          ),
                          const SizedBox(height: 6),
                          EditorialSegmented<int>(
                            options: _fpsOptions,
                            selected: _fpsOptions.contains(st.fpsLimit) ? st.fpsLimit : 60,
                            labelBuilder: (v) => '$v FPS',
                            onChanged: (v) => LauncherBridge.instance.saveSettings(fpsLimit: v),
                          ),
                          const SizedBox(height: 14),

                          const Text(
                            'GRAPHICS PRESET',
                            style: TextStyle(
                              color: RLTokens.textMuted,
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.2,
                            ),
                          ),
                          const SizedBox(height: 6),
                          EditorialSegmented<String>(
                            options: _qualityOptions,
                            selected: _qualityOptions.contains(normQuality) ? normQuality : 'High',
                            labelBuilder: (v) => v,
                            onChanged: (v) => LauncherBridge.instance.saveSettings(
                              graphicsQuality: v == 'Med' ? 'Medium' : v,
                            ),
                          ),
                          const SizedBox(height: 10),

                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'SampVoice Audio',
                                      style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800),
                                    ),
                                    Text(
                                      st.micPermissionGranted
                                          ? 'Microphone active (48 kHz Opus)'
                                          : 'Microphone permission required',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: st.micPermissionGranted ? RLTokens.accentEmerald : RLTokens.accentGold,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Switch.adaptive(
                                value: st.voiceEnabled,
                                activeThumbColor: RLTokens.accentGold,
                                onChanged: (v) {
                                  LauncherBridge.instance.saveSettings(voiceEnabled: v);
                                  if (v && !st.micPermissionGranted) {
                                    LauncherBridge.instance.requestMicPermission();
                                  }
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                const SizedBox(width: 14),

                // Right: Storage & System
                Expanded(
                  child: EditorialPanel(
                    padding: const EdgeInsets.all(16),
                    borderRadius: RLTokens.radiusMd,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'SYSTEM & GAME DATA',
                          style: TextStyle(
                            color: RLTokens.textMuted,
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.2,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: RLTokens.surfaceInset,
                            borderRadius: BorderRadius.circular(RLTokens.radiusSm),
                            border: Border.all(color: RLTokens.borderSubtle),
                          ),
                          child: Column(
                            children: [
                              _MetricRow(label: 'Client Build', value: 'v${st.appVersion}'),
                              const Divider(height: 14, color: RLTokens.borderSubtle),
                              _MetricRow(label: 'Platform', value: st.platform.toUpperCase()),
                              const Divider(height: 14, color: RLTokens.borderSubtle),
                              _MetricRow(
                                label: 'Game Data',
                                value: st.dataReady ? 'VERIFIED' : 'SYNC NEEDED',
                                valueColor: st.dataReady ? RLTokens.accentEmerald : RLTokens.accentGold,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),

                        ScaleTap(
                          onTap: st.isSyncing ? null : () => LauncherBridge.instance.syncGameData(),
                          child: Container(
                            height: 44,
                            decoration: BoxDecoration(
                              color: st.isSyncing ? const Color(0x66FFFFFF) : Colors.white,
                              borderRadius: BorderRadius.circular(RLTokens.radiusSm),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: const [
                                Icon(Icons.verified_rounded, color: RLTokens.textOnLight, size: 17),
                                SizedBox(width: 7),
                                Text(
                                  'VERIFY / REPAIR FILES',
                                  style: TextStyle(
                                    color: RLTokens.textOnLight,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 0.8,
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
                            height: 42,
                            decoration: BoxDecoration(
                              color: const Color(0x1FEF4444),
                              borderRadius: BorderRadius.circular(RLTokens.radiusSm),
                              border: Border.all(color: const Color(0x55EF4444)),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: const [
                                Icon(Icons.cleaning_services_rounded, color: RLTokens.accentDanger, size: 15),
                                SizedBox(width: 7),
                                Text(
                                  'CLEAR CACHE',
                                  style: TextStyle(
                                    color: RLTokens.accentDanger,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 0.8,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const Spacer(),
                        ScaleTap(
                          onTap: () => LauncherBridge.instance.requestMicPermission(),
                          child: Container(
                            height: 38,
                            decoration: BoxDecoration(
                              color: const Color(0x14FFFFFF),
                              borderRadius: BorderRadius.circular(RLTokens.radiusSm),
                              border: Border.all(color: RLTokens.borderSubtle),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: const [
                                Icon(Icons.mic_rounded, color: RLTokens.accentEmerald, size: 15),
                                SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    'CHECK MIC PERMISSION',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.7,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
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

class _MetricRow extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;

  const _MetricRow({required this.label, required this.value, this.valueColor});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(color: RLTokens.textMuted, fontSize: 12, fontWeight: FontWeight.w600)),
        Text(
          value,
          style: TextStyle(
            color: valueColor ?? Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w900,
          ),
        ),
      ],
    );
  }
}
