import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'bridge/launcher_bridge.dart';
import 'screens/play_tab.dart';
import 'screens/settings_tab.dart';
import 'screens/shop_tab.dart';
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
        scaffoldBackgroundColor: const Color(0xFF070B14),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF38BDF8),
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

class _LauncherShellState extends State<LauncherShell> {
  int _tabIndex = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Full-bleed cinematic artwork
          Image.asset(
            'assets/images/bg_launcher_cinematic.jpg',
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => Container(color: const Color(0xFF0A0F1D)),
          ),

          // Atmospheric dark gradient scrim (matches Android + iOS reference)
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0x88070B14),
                  Color(0x33070B14),
                  Color(0xCC060912),
                ],
                stops: [0.0, 0.45, 1.0],
              ),
            ),
          ),

          // Main SafeArea Content
          SafeArea(
            child: ValueListenableBuilder<LauncherState>(
              valueListenable: LauncherBridge.instance.state,
              builder: (context, st, _) {
                return Column(
                  children: [
                    // Floating Glass Top Bar: PLAY | SHOP | SETTINGS
                    Padding(
                      padding: const EdgeInsets.only(top: 10, bottom: 4),
                      child: GlassTopTabBar(
                        selectedIndex: _tabIndex,
                        onSelected: (i) => setState(() => _tabIndex = i),
                      ),
                    ),

                    // Tab Body
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        switchInCurve: Curves.easeOut,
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
