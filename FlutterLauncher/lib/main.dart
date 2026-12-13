import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'bridge/launcher_bridge.dart';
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
          primary: RLTokens.accentCyan,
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
      duration: const Duration(seconds: 20),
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
          // Subtle ambient Ken Burns motion on the cinematic background
          AnimatedBuilder(
            animation: _bgMotion,
            builder: (context, child) {
              final scale = 1.0 + (_bgMotion.value * 0.055);
              return Transform.scale(scale: scale, child: child);
            },
            child: Image.asset(
              'assets/images/bg_launcher_cinematic.jpg',
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(color: RLTokens.bgBase),
            ),
          ),

          // Multi-stop atmospheric scrim for crisp WCAG AA+ glass legibility
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0x99050912),
                  Color(0x28060A13),
                  Color(0xD8050811),
                ],
                stops: [0.0, 0.42, 1.0],
              ),
            ),
          ),

          // Main SafeArea Shell
          SafeArea(
            child: ValueListenableBuilder<LauncherState>(
              valueListenable: LauncherBridge.instance.state,
              builder: (context, st, _) {
                final liveLabel = st.serverOnline
                    ? '${st.onlinePlayers}/${st.maxPlayers}  •  ${st.pingMs}ms'
                    : 'SERVER READY';

                return Column(
                  children: [
                    // Top Bar: Brand Monogram | Center Glass Pill Tabs | Live Status Pill
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
                      child: Row(
                        children: [
                          // Left Brand Pill
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 30,
                                    height: 30,
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(9),
                                      boxShadow: const [
                                        BoxShadow(
                                          color: Color(0x44FFFFFF),
                                          blurRadius: 10,
                                        ),
                                      ],
                                    ),
                                    alignment: Alignment.center,
                                    child: const Text(
                                      'RL',
                                      style: TextStyle(
                                        color: RLTokens.textOnLight,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: -0.5,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  const Flexible(
                                    child: Text(
                                      'REAL LIFE',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 1.6,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),

                          // Center Floating Frosted Tab Bar
                          GlassTopTabBar(
                            selectedIndex: _tabIndex,
                            onSelected: (i) => setState(() => _tabIndex = i),
                          ),

                          // Right Live Status Pill
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: StatusDotBadge(
                                online: st.serverOnline,
                                label: liveLabel,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Tab Body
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
      case 0:
      default:
        return PlayTab(state: st);
    }
  }
}
