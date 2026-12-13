import 'package:material_ui/material_ui.dart';
import '../bridge/launcher_bridge.dart';
import '../widgets/glass_widgets.dart';

class PlayTab extends StatefulWidget {
  final LauncherState state;

  const PlayTab({super.key, required this.state});

  @override
  State<PlayTab> createState() => _PlayTabState();
}

class _PlayTabState extends State<PlayTab> {
  late final TextEditingController _nickCtrl;
  String? _nickError;

  @override
  void initState() {
    super.initState();
    _nickCtrl = TextEditingController(text: widget.state.nickname);
  }

  @override
  void didUpdateWidget(covariant PlayTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.nickname != widget.state.nickname &&
        _nickCtrl.text != widget.state.nickname) {
      _nickCtrl.text = widget.state.nickname;
    }
  }

  @override
  void dispose() {
    _nickCtrl.dispose();
    super.dispose();
  }

  void _onPlayPressed() {
    final nick = _nickCtrl.text.trim();
    if (nick.length < 3 || nick.length > 20 || nick.contains(' ')) {
      setState(() {
        _nickError = 'Use 3–20 characters without spaces (e.g. John_Doe)';
      });
      return;
    }
    setState(() => _nickError = null);
    LauncherBridge.instance.saveNickname(nick);
    LauncherBridge.instance.startPlay(nick);
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    final statusText = st.serverOnline
        ? 'ONLINE  •  ${st.onlinePlayers}/${st.maxPlayers}  •  ${st.pingMs}ms'
        : 'SERVER READY  •  ${st.serverHost}:${st.serverPort}';

    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 10, 22, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (st.updateAvailable)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: GlassPanel(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                borderRadius: 12,
                tint: const Color(0xAA0EA5E9),
                borderColor: const Color(0x8838BDF8),
                child: Row(
                  children: [
                    const Icon(Icons.system_update_rounded, color: Colors.white, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Update ${st.updateVersion} available${st.updateChangelog.isNotEmpty ? ' — ${st.updateChangelog}' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: () => LauncherBridge.instance.openUrl(st.updateUrl),
                      style: TextButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: const Color(0xFF0A0E17),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text('UPDATE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                    ),
                  ],
                ),
              ),
            ),

          const Spacer(),

          // Bottom Hero Row: Left Brand + Live Server Info | Right Glass Play Card
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // Left Hero Branding
              Expanded(
                flex: 11,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    StatusDotBadge(online: st.serverOnline, label: statusText),
                    const SizedBox(height: 10),
                    const Text(
                      'REAL LIFE',
                      style: TextStyle(
                        fontSize: 34,
                        height: 0.96,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.4,
                        color: Colors.white,
                        shadows: [
                          Shadow(color: Color(0xCC000000), blurRadius: 18, offset: Offset(0, 4)),
                        ],
                      ),
                    ),
                    const Text(
                      'ROLEPLAY',
                      style: TextStyle(
                        fontSize: 22,
                        height: 1.05,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 4.0,
                        color: Color(0xFF38BDF8),
                        shadows: [
                          Shadow(color: Color(0xCC000000), blurRadius: 14, offset: Offset(0, 3)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${st.serverName}  •  ${st.gamemode}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xCCFFFFFF),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(width: 18),

              // Right Glass Launch Dock
              Expanded(
                flex: 9,
                child: GlassPanel(
                  padding: const EdgeInsets.all(14),
                  borderRadius: 18,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'CHARACTER NAME',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.1,
                          color: Color(0x99FFFFFF),
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _nickCtrl,
                        onSubmitted: (_) => _onPlayPressed(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                        decoration: InputDecoration(
                          hintText: 'First_Last',
                          hintStyle: const TextStyle(color: Color(0x66FFFFFF)),
                          prefixIcon: const Icon(Icons.person_outline_rounded, color: Color(0xAAFFFFFF), size: 18),
                          filled: true,
                          fillColor: const Color(0x44000000),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(11),
                            borderSide: const BorderSide(color: Color(0x33FFFFFF)),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(11),
                            borderSide: const BorderSide(color: Color(0x28FFFFFF)),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(11),
                            borderSide: const BorderSide(color: Color(0xFF38BDF8), width: 1.4),
                          ),
                        ),
                      ),
                      if (_nickError != null) ...[
                        const SizedBox(height: 5),
                        Text(
                          _nickError!,
                          style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                      ],
                      const SizedBox(height: 10),

                      // Sync Progress / Status
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              st.syncStatus,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xBBFFFFFF),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (st.isSyncing)
                            Text(
                              '${(st.syncProgress * 100).round()}%',
                              style: const TextStyle(
                                color: Color(0xFF38BDF8),
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                        ],
                      ),
                      if (st.isSyncing) ...[
                        const SizedBox(height: 5),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(99),
                          child: LinearProgressIndicator(
                            value: st.syncProgress.clamp(0.0, 1.0),
                            minHeight: 5,
                            backgroundColor: const Color(0x33FFFFFF),
                            valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF38BDF8)),
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),

                      // Primary Crisp White PLAY NOW Button
                      Row(
                        children: [
                          Expanded(
                            child: SizedBox(
                              height: 44,
                              child: ElevatedButton.icon(
                                onPressed: st.isSyncing ? null : _onPlayPressed,
                                icon: const Icon(Icons.play_arrow_rounded, size: 22),
                                label: Text(
                                  st.isSyncing ? 'SYNCING...' : 'PLAY NOW',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 1.0,
                                  ),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  foregroundColor: const Color(0xFF0A0E17),
                                  disabledBackgroundColor: const Color(0x66FFFFFF),
                                  elevation: 0,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            height: 44,
                            width: 44,
                            child: OutlinedButton(
                              onPressed: st.isSyncing ? null : () => LauncherBridge.instance.syncGameData(),
                              style: OutlinedButton.styleFrom(
                                padding: EdgeInsets.zero,
                                foregroundColor: Colors.white,
                                side: const BorderSide(color: Color(0x44FFFFFF)),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: const Icon(Icons.sync_rounded, size: 19),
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
        ],
      ),
    );
  }
}
