import 'package:material_ui/material_ui.dart';
import '../bridge/launcher_bridge.dart';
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
  static const List<String> _qualityOptions = ['Low', 'Medium', 'High', 'Ultra'];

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

    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Left Column: Connection & Performance
          Expanded(
            child: GlassPanel(
              padding: const EdgeInsets.all(14),
              borderRadius: 18,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'GAMEPLAY & PERFORMANCE',
                      style: TextStyle(
                        color: Color(0xFF38BDF8),
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Server IP:Port
                    const Text('Server Address', style: TextStyle(color: Color(0xBBFFFFFF), fontSize: 11, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _serverCtrl,
                            onSubmitted: (_) => _applyServerAddress(),
                            style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                            decoration: InputDecoration(
                              isDense: true,
                              filled: true,
                              fillColor: const Color(0x44000000),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(9),
                                borderSide: const BorderSide(color: Color(0x33FFFFFF)),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        ElevatedButton(
                          onPressed: _applyServerAddress,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0EA5E9),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                            minimumSize: Size.zero,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                          ),
                          child: const Text('SET', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // FPS Limit
                    const Text('FPS Limit', style: TextStyle(color: Color(0xBBFFFFFF), fontSize: 11, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      children: _fpsOptions.map((fps) {
                        final active = st.fpsLimit == fps;
                        return ChoiceChip(
                          label: Text('$fps FPS'),
                          selected: active,
                          onSelected: (_) => LauncherBridge.instance.saveSettings(fpsLimit: fps),
                          selectedColor: Colors.white,
                          backgroundColor: const Color(0x44000000),
                          labelStyle: TextStyle(
                            color: active ? const Color(0xFF0A0E17) : Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                          visualDensity: VisualDensity.compact,
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 10),

                    // Graphics Quality
                    const Text('Graphics Preset', style: TextStyle(color: Color(0xBBFFFFFF), fontSize: 11, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      children: _qualityOptions.map((q) {
                        final active = st.graphicsQuality == q;
                        return ChoiceChip(
                          label: Text(q),
                          selected: active,
                          onSelected: (_) => LauncherBridge.instance.saveSettings(graphicsQuality: q),
                          selectedColor: const Color(0xFF38BDF8),
                          backgroundColor: const Color(0x44000000),
                          labelStyle: TextStyle(
                            color: active ? const Color(0xFF0A0E17) : Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                          visualDensity: VisualDensity.compact,
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 8),

                    // Voice Chat Switch
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('SampVoice Audio', style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700)),
                      subtitle: Text(
                        st.micPermissionGranted ? 'Microphone ready (48 kHz Opus)' : 'Microphone permission required',
                        style: const TextStyle(color: Color(0x99FFFFFF), fontSize: 10.5),
                      ),
                      value: st.voiceEnabled,
                      activeThumbColor: const Color(0xFF38BDF8),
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

          // Right Column: Data Management & Build Info
          Expanded(
            child: GlassPanel(
              padding: const EdgeInsets.all(14),
              borderRadius: 18,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'GAME DATA & CLIENT',
                    style: TextStyle(
                      color: Color(0xFF38BDF8),
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 10),
                  _InfoRow(label: 'Client Version', value: 'v${st.appVersion}'),
                  _InfoRow(label: 'Platform', value: st.platform.toUpperCase()),
                  _InfoRow(label: 'Data Status', value: st.dataReady ? 'Verified' : 'Sync Needed'),
                  const SizedBox(height: 12),

                  ElevatedButton.icon(
                    onPressed: st.isSyncing ? null : () => LauncherBridge.instance.syncGameData(),
                    icon: const Icon(Icons.verified_rounded, size: 17),
                    label: const Text('VERIFY / REPAIR GAME DATA', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xFF0A0E17),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => LauncherBridge.instance.clearCache(),
                    icon: const Icon(Icons.cleaning_services_rounded, size: 16),
                    label: const Text('CLEAR CEF / DOWNLOAD CACHE', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFFCA5A5),
                      side: const BorderSide(color: Color(0x55F87171)),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  const Spacer(),
                  Row(
                    children: [
                      Expanded(
                        child: TextButton.icon(
                          onPressed: () => LauncherBridge.instance.openUrl('https://discord.gg/realliferoleplay'),
                          icon: const Icon(Icons.forum_rounded, size: 16, color: Color(0xFF38BDF8)),
                          label: const Text('DISCORD', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
                        ),
                      ),
                      Expanded(
                        child: TextButton.icon(
                          onPressed: () => LauncherBridge.instance.requestMicPermission(),
                          icon: const Icon(Icons.mic_rounded, size: 16, color: Color(0xFF22C55E)),
                          label: const Text('MIC CHECK', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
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

  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: Color(0x99FFFFFF), fontSize: 12)),
          Text(value, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}
