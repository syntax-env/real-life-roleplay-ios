import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../bridge/launcher_bridge.dart';
import '../theme/rl_tokens.dart';
import 'glass_widgets.dart';

/// Frosted glass Crash Log viewer modal with Copy, Refresh, and Clear actions.
Future<void> showCrashLogModal(BuildContext context) async {
  await showDialog<void>(
    context: context,
    barrierColor: const Color(0x99000000),
    builder: (_) => const _CrashLogDialog(),
  );
}

class _CrashLogDialog extends StatefulWidget {
  const _CrashLogDialog();

  @override
  State<_CrashLogDialog> createState() => _CrashLogDialogState();
}

class _CrashLogDialogState extends State<_CrashLogDialog> {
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
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
      child: GlassPanel(
        padding: const EdgeInsets.all(16),
        borderRadius: RLTokens.radiusLg,
        tint: const Color(0xEB0A101E),
        borderColor: hasLog
            ? RLTokens.accentDanger.withValues(alpha: 0.55)
            : RLTokens.borderBright,
        child: SizedBox(
          width: 640,
          height: 320,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                children: [
                  Icon(
                    Icons.bug_report_rounded,
                    color: hasLog ? RLTokens.accentDanger : RLTokens.accentCyan,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    'CRASH LOG',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (_copied)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: RLTokens.accentEmerald.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(RLTokens.radiusPill),
                      ),
                      child: const Text(
                        'COPIED!',
                        style: TextStyle(
                          color: RLTokens.accentEmerald,
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  const Spacer(),
                  IconButton(
                    onPressed: _loadLog,
                    tooltip: 'Refresh',
                    icon: const Icon(Icons.refresh_rounded, color: RLTokens.textSecondary, size: 19),
                    visualDensity: VisualDensity.compact,
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: 'Close',
                    icon: const Icon(Icons.close_rounded, color: Colors.white, size: 20),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Log Body
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: const Color(0x9903060C),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: RLTokens.borderSubtle),
                  ),
                  child: _loading
                      ? const Center(
                          child: SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: RLTokens.accentCyan,
                            ),
                          ),
                        )
                      : !hasLog
                          ? const Center(
                              child: Text(
                                'No crash logs recorded.',
                                style: TextStyle(
                                  color: RLTokens.textMuted,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            )
                          : SingleChildScrollView(
                              child: SelectableText(
                                _logText,
                                style: const TextStyle(
                                  color: Color(0xFFE2E8F0),
                                  fontFamily: 'monospace',
                                  fontSize: 10.8,
                                  height: 1.38,
                                ),
                              ),
                            ),
                ),
              ),
              const SizedBox(height: 12),

              // Action Bar
              Row(
                children: [
                  ScaleTap(
                    onTap: hasLog ? _clearLog : null,
                    child: Container(
                      height: 38,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: hasLog ? const Color(0x22F87171) : const Color(0x11FFFFFF),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: hasLog ? const Color(0x55F87171) : RLTokens.borderSubtle,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        'CLEAR',
                        style: TextStyle(
                          color: hasLog ? RLTokens.accentDanger : RLTokens.textMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.7,
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  ScaleTap(
                    onTap: hasLog ? _copyLog : null,
                    child: Container(
                      height: 38,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      decoration: BoxDecoration(
                        color: hasLog ? Colors.white : const Color(0x33FFFFFF),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.copy_rounded,
                            size: 15,
                            color: hasLog ? RLTokens.textOnLight : RLTokens.textMuted,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _copied ? 'COPIED TO CLIPBOARD' : 'COPY CRASH LOG',
                            style: TextStyle(
                              color: hasLog ? RLTokens.textOnLight : RLTokens.textMuted,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.6,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
