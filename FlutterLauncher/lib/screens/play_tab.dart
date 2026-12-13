import 'package:material_ui/material_ui.dart';
import '../bridge/launcher_bridge.dart';
import '../theme/rl_tokens.dart';
import '../widgets/glass_widgets.dart';

class PlayTab extends StatefulWidget {
  final LauncherState state;
  final VoidCallback onOpenCrashLog;

  const PlayTab({
    super.key,
    required this.state,
    required this.onOpenCrashLog,
  });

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
        _nickError = '3–20 characters, no spaces (e.g. John_Doe)';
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

    return Padding(
      padding: const EdgeInsets.fromLTRB(26, 8, 26, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Optional Crash / Update Editorial Alerts
          if (st.hasCrashLog)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ScaleTap(
                onTap: widget.onOpenCrashLog,
                child: EditorialPanel(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  borderRadius: RLTokens.radiusSm,
                  color: const Color(0xCC450A0A),
                  borderColor: RLTokens.accentDanger.withValues(alpha: 0.65),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: const [
                      Icon(Icons.bug_report_rounded, color: Color(0xFFFCA5A5), size: 16),
                      SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'PREVIOUS SESSION CRASHED  —  OPEN CRASH LOGS',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.9,
                          ),
                        ),
                      ),
                      SizedBox(width: 6),
                      Icon(Icons.arrow_forward_rounded, color: Color(0xFFFCA5A5), size: 14),
                    ],
                  ),
                ),
              ),
            ),

          if (st.updateAvailable)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ScaleTap(
                onTap: () => LauncherBridge.instance.openUrl(st.updateUrl),
                child: EditorialPanel(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  borderRadius: RLTokens.radiusSm,
                  color: const Color(0xCC0C4A6E),
                  borderColor: RLTokens.accentCyan.withValues(alpha: 0.65),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.system_update_rounded, color: Colors.white, size: 16),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'UPDATE ${st.updateVersion} AVAILABLE  —  TAP TO DOWNLOAD',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.9,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          const Spacer(),

          // GTA VI Editorial Hero Headline
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 24,
                height: 2.5,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [RLTokens.accentGold, RLTokens.accentCoral],
                  ),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 10),
              const Text(
                'SEASON 03  •  CROSS-PLATFORM EDITION',
                style: TextStyle(
                  color: RLTokens.accentGold,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 2.2,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          const Text(
            'REAL LIFE',
            style: TextStyle(
              fontSize: 48,
              height: 0.92,
              fontWeight: FontWeight.w900,
              letterSpacing: -1.4,
              color: Colors.white,
              shadows: [
                Shadow(color: Color(0xD9000000), blurRadius: 28, offset: Offset(0, 8)),
              ],
            ),
          ),
          const Text(
            'ROLEPLAY',
            style: TextStyle(
              fontSize: 22,
              height: 1.15,
              fontWeight: FontWeight.w800,
              letterSpacing: 7.5,
              color: Color(0xE6FFFFFF),
              shadows: [
                Shadow(color: Color(0xCC000000), blurRadius: 18, offset: Offset(0, 4)),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '${st.serverName}  //  ${st.gamemode}  •  48 kHz Voice & Custom CEF',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: RLTokens.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),

          const SizedBox(height: 20),

          // Console Action Bar: [ PLAY NOW ]  [ Character Name Input ]  [ Sync ]
          Row(
            children: [
              // Primary AAA White CTA
              ScaleTap(
                onTap: st.isSyncing ? null : _onPlayPressed,
                child: Container(
                  height: 50,
                  padding: const EdgeInsets.symmetric(horizontal: 26),
                  decoration: BoxDecoration(
                    color: st.isSyncing ? const Color(0x66FFFFFF) : Colors.white,
                    borderRadius: BorderRadius.circular(RLTokens.radiusSm),
                    boxShadow: st.isSyncing
                        ? null
                        : const [
                            BoxShadow(
                              color: Color(0x4DFFFFFF),
                              blurRadius: 20,
                              offset: Offset(0, 6),
                            ),
                          ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.play_arrow_rounded, color: RLTokens.textOnLight, size: 24),
                      const SizedBox(width: 6),
                      Text(
                        st.isSyncing ? 'SYNCING...' : 'PLAY NOW',
                        style: const TextStyle(
                          color: RLTokens.textOnLight,
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(width: 12),

              // Inline Character Name Capsule
              SizedBox(
                width: 220,
                height: 50,
                child: EditorialPanel(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  borderRadius: RLTokens.radiusSm,
                  borderColor: _nickError != null ? RLTokens.accentDanger : RLTokens.borderMedium,
                  child: Row(
                    children: [
                      const Icon(Icons.person_rounded, color: RLTokens.accentGold, size: 17),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _nickCtrl,
                          onSubmitted: (_) => _onPlayPressed(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                          ),
                          decoration: const InputDecoration(
                            hintText: 'Character_Name',
                            hintStyle: TextStyle(color: RLTokens.textMuted, fontSize: 12.5),
                            border: InputBorder.none,
                            isDense: true,
                            contentPadding: EdgeInsets.zero,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(width: 10),

              // Verify / Sync Button
              ScaleTap(
                onTap: st.isSyncing ? null : () => LauncherBridge.instance.syncGameData(),
                child: SizedBox(
                  height: 50,
                  child: EditorialPanel(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    borderRadius: RLTokens.radiusSm,
                    borderColor: RLTokens.borderMedium,
                    child: Row(
                      children: [
                        Icon(
                          st.dataReady ? Icons.verified_rounded : Icons.sync_rounded,
                          color: st.dataReady ? RLTokens.accentEmerald : RLTokens.accentGold,
                          size: 17,
                        ),
                        const SizedBox(width: 7),
                        Text(
                          st.dataReady ? 'VERIFIED' : 'SYNC DATA',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.9,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),

          if (_nickError != null) ...[
            const SizedBox(height: 6),
            Text(
              _nickError!,
              style: const TextStyle(
                color: RLTokens.accentDanger,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],

          // Subtle Bottom Sync Bar when active
          if (st.isSyncing) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: st.syncProgress.clamp(0.0, 1.0),
                      minHeight: 4,
                      backgroundColor: const Color(0x28FFFFFF),
                      valueColor: const AlwaysStoppedAnimation<Color>(RLTokens.accentGold),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  '${st.syncStatus}  (${(st.syncProgress * 100).round()}%)',
                  style: const TextStyle(
                    color: RLTokens.textSecondary,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
