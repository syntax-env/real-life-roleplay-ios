import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'bridge/launcher_bridge.dart';
import 'screens/crash_log_tab.dart';
import 'screens/play_tab.dart';
import 'screens/settings_tab.dart';
import 'screens/shop_tab.dart';
import 'theme/rl_tokens.dart';
import 'widgets/glass_widgets.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  SystemChrome.setPreferredOrientations(const [
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  LauncherBridge.instance.initialize();
  runApp(const RealLifeLauncherApp());
}

class RealLifeLauncherApp extends StatelessWidget {
  const RealLifeLauncherApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Real Life Roleplay',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: RLTokens.bgBase,
        colorScheme: const ColorScheme.dark(
          primary: RLTokens.accentGold,
          secondary: Colors.white,
        ),
      ),
      home: const LauncherShell(),
    );
  }
}

class LauncherShell extends StatefulWidget {
  const LauncherShell({super.key});

  @override
  State<LauncherShell> createState() => _LauncherShellState();
}

class _LauncherShellState extends State<LauncherShell>
    with SingleTickerProviderStateMixin {
  int _tabIndex = 0;
  late final AnimationController _bgMotion;

  @override
  void initState() {
    super.initState();
    _bgMotion = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 22),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _bgMotion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Ambient Ken Burns cinematic backdrop
          AnimatedBuilder(
            animation: _bgMotion,
            builder: (context, child) {
              final scale = 1.0 + (_bgMotion.value * 0.06);
              return Transform.scale(scale: scale, child: child);
            },
            child: Image.asset(
              'assets/images/bg_launcher_cinematic.jpg',
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(color: RLTokens.bgBase),
            ),
          ),

          // Directional GTA VI editorial vignette (dark left + bottom, open right artwork)
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [
                  Color(0xD907080D),
                  Color(0x8807080D),
                  Color(0x2207080D),
                ],
                stops: [0.0, 0.48, 1.0],
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0x7A07080D),
                  Color(0x0007080D),
                  Color(0xDE06070B),
                ],
                stops: [0.0, 0.45, 1.0],
              ),
            ),
          ),

          // Main Console Layout: Left Sidebar Rail + Right Editorial Stage
          SafeArea(
            child: ValueListenableBuilder<LauncherState>(
              valueListenable: LauncherBridge.instance.state,
              builder: (context, st, _) {
                final railItems = [
                  const RailNavItem(label: 'PLAY', icon: Icons.play_arrow_rounded),
                  const RailNavItem(label: 'STORE', icon: Icons.storefront_rounded),
                  const RailNavItem(label: 'CONFIG', icon: Icons.tune_rounded),
                  RailNavItem(
                    label: 'LOGS',
                    icon: Icons.bug_report_rounded,
                    hasAlertDot: st.hasCrashLog,
                  ),
                ];

                return Row(
                  children: [
                    // Left Vertical Console Rail
                    ConsoleSidebarRail(
                      selectedIndex: _tabIndex,
                      onSelected: (i) => setState(() => _tabIndex = i),
                      items: railItems,
                      onDiscordTap: () => LauncherBridge.instance.openUrl('https://discord.gg/realliferoleplay'),
                    ),

                    // Right Editorial Stage
                    Expanded(
                      child: Column(
                        children: [
                          // Top Editorial Telemetry Strip
                          Padding(
                            padding: const EdgeInsets.fromLTRB(26, 12, 24, 0),
                            child: Row(
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: st.serverOnline ? RLTokens.accentEmerald : RLTokens.accentGold,
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: (st.serverOnline ? RLTokens.accentEmerald : RLTokens.accentGold)
                                            .withValues(alpha: 0.8),
                                        blurRadius: 8,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  st.serverOnline
                                      ? 'ONLINE  •  ${st.onlinePlayers}/${st.maxPlayers} PLAYERS  •  ${st.pingMs}MS'
                                      : 'SERVER READY  •  ${st.serverHost}:${st.serverPort}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.2,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  '${st.platform.toUpperCase()}  •  v${st.appVersion}',
                                  style: const TextStyle(
                                    color: RLTokens.textMuted,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.2,
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // Active Screen
                          Expanded(
                            child: AnimatedSwitcher(
                              duration: RLTokens.smooth,
                              switchInCurve: Curves.easeOutCubic,
                              switchOutCurve: Curves.easeIn,
                              child: KeyedSubtree(
                                key: ValueKey<int>(_tabIndex),
                                child: _buildTab(st),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTab(LauncherState st) {
    switch (_tabIndex) {
      case 1:
        return const ShopTab();
      case 2:
        return SettingsTab(state: st);
      case 3:
        return const CrashLogTab();
      case 0:
      default:
        return PlayTab(
          state: st,
          onOpenCrashLog: () => setState(() => _tabIndex = 3),
        );
    }
  }
}
