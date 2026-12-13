import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../bridge/launcher_bridge.dart';
import '../theme/rl_tokens.dart';
import '../widgets/glass_widgets.dart';

/// Dedicated Console Crash Log View (accessible straight from the left sidebar rail).
class CrashLogTab extends StatefulWidget {
  const CrashLogTab({super.key});

  @override
  State<CrashLogTab> createState() => _CrashLogTabState();
}

class _CrashLogTabState extends State<CrashLogTab> {
  String _logText = '';
  bool _loading = true;
  bool _copied = false;

  @override
  void initState() {
    super.initState();
    _loadLog();
  }

  Future<void> _loadLog() async {
    setState(() => _loading = true);
    final log = await LauncherBridge.instance.getCrashLog();
    if (!mounted) return;
    setState(() {
      _logText = log;
      _loading = false;
    });
  }

  Future<void> _copyLog() async {
    if (_logText.trim().isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _logText));
    if (!mounted) return;
    setState(() => _copied = true);
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _clearLog() async {
    await LauncherBridge.instance.clearCrashLog();
    if (!mounted) return;
    setState(() {
      _logText = '';
      _copied = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final hasLog = _logText.trim().isNotEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Editorial Section Header
          Row(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  Text(
                    'DIAGNOSTICS',
                    style: TextStyle(
                      color: RLTokens.accentGold,
                      fontSize: 10,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.8,
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'CRASH LOGS',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.3,
                    ),
                  ),
                ],
              ),
              const Spacer(),
              ScaleTap(
                onTap: _loadLog,
                child: EditorialPanel(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  borderRadius: RLTokens.radiusSm,
                  child: Row(
                    children: const [
                      Icon(Icons.refresh_rounded, color: RLTokens.textSecondary, size: 15),
                      SizedBox(width: 6),
                      Text(
                        'REFRESH',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ScaleTap(
                onTap: hasLog ? _clearLog : null,
                child: EditorialPanel(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  borderRadius: RLTokens.radiusSm,
                  color: hasLog ? const Color(0x33EF4444) : RLTokens.surfaceCard,
                  borderColor: hasLog ? const Color(0x66EF4444) : RLTokens.borderSubtle,
                  child: Text(
                    'CLEAR',
                    style: TextStyle(
                      color: hasLog ? RLTokens.accentDanger : RLTokens.textMuted,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ScaleTap(
                onTap: hasLog ? _copyLog : null,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                    color: hasLog ? Colors.white : const Color(0x28FFFFFF),
                    borderRadius: BorderRadius.circular(RLTokens.radiusSm),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _copied ? Icons.check_rounded : Icons.copy_rounded,
                        size: 14,
                        color: hasLog ? RLTokens.textOnLight : RLTokens.textMuted,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _copied ? 'COPIED' : 'COPY LOG',
                        style: TextStyle(
                          color: hasLog ? RLTokens.textOnLight : RLTokens.textMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Terminal Log Panel
          Expanded(
            child: EditorialPanel(
              padding: const EdgeInsets.all(14),
              borderRadius: RLTokens.radiusMd,
              color: const Color(0xD905070C),
              borderColor: hasLog
                  ? RLTokens.accentDanger.withValues(alpha: 0.45)
                  : RLTokens.borderSubtle,
              child: _loading
                  ? const Center(
                      child: SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: RLTokens.accentGold,
                        ),
                      ),
                    )
                  : !hasLog
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: const [
                              Icon(Icons.verified_user_rounded, color: RLTokens.accentEmerald, size: 30),
                              SizedBox(height: 8),
                              Text(
                                'NO CRASH LOGS RECORDED',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.0,
                                ),
                              ),
                              SizedBox(height: 3),
                              Text(
                                'Your recent game sessions exited cleanly.',
                                style: TextStyle(color: RLTokens.textMuted, fontSize: 11.5),
                              ),
                            ],
                          ),
                        )
                      : SingleChildScrollView(
                          child: SelectableText(
                            _logText,
                            style: const TextStyle(
                              color: Color(0xFFE2E8F0),
                              fontFamily: 'monospace',
                              fontSize: 11,
                              height: 1.42,
                            ),
                          ),
                        ),
            ),
          ),
        ],
      ),
    );
  }
}
