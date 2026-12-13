import 'package:material_ui/material_ui.dart';
import '../bridge/launcher_bridge.dart';
import '../theme/rl_tokens.dart';
import '../widgets/crash_log_modal.dart';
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
    final initial = _nickCtrl.text.trim().isNotEmpty
        ? _nickCtrl.text.trim().substring(0, 1).toUpperCase()
        : 'R';

    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (st.hasCrashLog)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ScaleTap(
                onTap: () => showCrashLogModal(context),
                child: GlassPanel(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  borderRadius: RLTokens.radiusMd,
                  tint: const Color(0x997F1D1D),
                  borderColor: const Color(0x88F87171),
                  child: Row(
                    children: const [
                      Icon(Icons.bug_report_rounded, color: Color(0xFFFCA5A5), size: 17),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Previous session crashed — tap to view & copy crash log',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      SizedBox(width: 8),
                      Text(
                        'VIEW LOG',
                        style: TextStyle(
                          color: Color(0xFFFCA5A5),
                          fontSize: 10.5,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          if (st.updateAvailable)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: GlassPanel(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                borderRadius: RLTokens.radiusMd,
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
                        foregroundColor: RLTokens.textOnLight,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text('UPDATE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900)),
                    ),
                  ],
                ),
              ),
            ),

          const Spacer(),

          // Bottom Hero Row: Left Editorial Branding | Right Frosted Launch Dock
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // Left Hero Typography
              Expanded(
                flex: 11,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: RLTokens.accentCyan.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(RLTokens.radiusPill),
                        border: Border.all(
                          color: RLTokens.accentCyan.withValues(alpha: 0.45),
                        ),
                      ),
                      child: const Text(
                        'SEASON 3  •  CROSS-PLATFORM',
                        style: TextStyle(
                          color: RLTokens.accentCyan,
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.3,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'REAL LIFE',
                      style: TextStyle(
                        fontSize: 38,
                        height: 0.94,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.6,
                        color: Colors.white,
                        shadows: [
                          Shadow(color: Color(0xCC000000), blurRadius: 22, offset: Offset(0, 6)),
                        ],
                      ),
                    ),
                    const Text(
                      'ROLEPLAY',
                      style: TextStyle(
                        fontSize: 21,
                        height: 1.12,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 4.8,
                        color: RLTokens.accentCyan,
                        shadows: [
                          Shadow(color: Color(0xCC000000), blurRadius: 16, offset: Offset(0, 3)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${st.serverName}  •  ${st.gamemode}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: RLTokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(width: 20),

              // Right Frosted Launch Dock
              Expanded(
                flex: 9,
                child: GlassPanel(
                  padding: const EdgeInsets.all(15),
                  borderRadius: RLTokens.radiusLg,
                  borderColor: RLTokens.borderBright,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Profile Header Row
                      Row(
                        children: [
                          Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [Color(0xFF38BDF8), Color(0xFF0284C7)],
                              ),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              initial,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'CHARACTER IDENTITY',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.1,
                                    color: RLTokens.textMuted,
                                  ),
                                ),
                                Text(
                                  st.dataReady ? 'Ready to connect' : 'Data verification needed',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: st.dataReady ? RLTokens.accentEmerald : RLTokens.accentAmber,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // Character Name Input
                      TextField(
                        controller: _nickCtrl,
                        onChanged: (_) => setState(() {}),
                        onSubmitted: (_) => _onPlayPressed(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                        decoration: InputDecoration(
                          hintText: 'First_Last',
                          hintStyle: const TextStyle(color: RLTokens.textMuted),
                          prefixIcon: const Icon(Icons.badge_outlined, color: RLTokens.textSecondary, size: 18),
                          filled: true,
                          fillColor: RLTokens.glassInner,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(color: RLTokens.borderSubtle),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(color: RLTokens.borderSubtle),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(color: RLTokens.accentCyan, width: 1.4),
                          ),
                        ),
                      ),
                      if (_nickError != null) ...[
                        const SizedBox(height: 5),
                        Text(
                          _nickError!,
                          style: const TextStyle(
                            color: RLTokens.accentDanger,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),

                      // Sync Progress / Status Line
                      Row(
                        children: [
                          Icon(
                            st.isSyncing
                                ? Icons.downloading_rounded
                                : (st.dataReady ? Icons.verified_rounded : Icons.info_outline_rounded),
                            size: 14,
                            color: st.isSyncing
                                ? RLTokens.accentCyan
                                : (st.dataReady ? RLTokens.accentEmerald : RLTokens.accentAmber),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              st.syncStatus,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: RLTokens.textSecondary,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (st.isSyncing)
                            Text(
                              '${(st.syncProgress * 100).round()}%',
                              style: const TextStyle(
                                color: RLTokens.accentCyan,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                        ],
                      ),
                      if (st.isSyncing) ...[
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(RLTokens.radiusPill),
                          child: LinearProgressIndicator(
                            value: st.syncProgress.clamp(0.0, 1.0),
                            minHeight: 5,
                            backgroundColor: const Color(0x33FFFFFF),
                            valueColor: const AlwaysStoppedAnimation<Color>(RLTokens.accentCyan),
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),

                      // Primary Crisp White PLAY NOW Pill + Sync Button
                      Row(
                        children: [
                          Expanded(
                            child: ScaleTap(
                              onTap: st.isSyncing ? null : _onPlayPressed,
                              child: Container(
                                height: 46,
                                decoration: BoxDecoration(
                                  color: st.isSyncing ? const Color(0x66FFFFFF) : Colors.white,
                                  borderRadius: BorderRadius.circular(13),
                                  boxShadow: st.isSyncing
                                      ? null
                                      : const [
                                          BoxShadow(
                                            color: Color(0x4DFFFFFF),
                                            blurRadius: 16,
                                            offset: Offset(0, 4),
                                          ),
                                        ],
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Icon(Icons.play_arrow_rounded, color: RLTokens.textOnLight, size: 22),
                                    const SizedBox(width: 4),
                                    Text(
                                      st.isSyncing ? 'SYNCING...' : 'PLAY NOW',
                                      style: const TextStyle(
                                        color: RLTokens.textOnLight,
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 1.1,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ScaleTap(
                            onTap: st.isSyncing ? null : () => LauncherBridge.instance.syncGameData(),
                            child: Container(
                              width: 46,
                              height: 46,
                              decoration: BoxDecoration(
                                color: RLTokens.glassLight,
                                borderRadius: BorderRadius.circular(13),
                                border: Border.all(color: RLTokens.borderBright),
                              ),
                              alignment: Alignment.center,
                              child: const Icon(Icons.sync_rounded, color: Colors.white, size: 20),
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
