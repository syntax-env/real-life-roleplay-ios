import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/samp_models.dart';
import '../services/api_client.dart';
import '../services/data_updater.dart';
import '../services/samp_controller.dart';
import 'game_screen.dart';
import 'settings_tab.dart';
import 'shop_tab.dart';

class LauncherShell extends StatefulWidget {
  const LauncherShell({super.key});

  @override
  State<LauncherShell> createState() => _LauncherShellState();
}

class _LauncherShellState extends State<LauncherShell> {
  final _nicknameCtrl = TextEditingController(text: 'Heang_Ker');
  final _apiCtrl = TextEditingController(text: 'http://192.168.100.210:3332');
  final _updater = GameDataUpdater();
  final _samp = SampController();

  List<ServerInfo> _servers = const [ServerInfo.fallback];
  bool _loadingServers = false;
  String? _apiError;
  int _tabIndex = 0;

  @override
  void initState() {
    super.initState();
    _loadPrefsAndRefresh();
  }

  Future<void> _loadPrefsAndRefresh() async {
    final prefs = await SharedPreferences.getInstance();
    final savedNick = prefs.getString('rlrp.nickname');
    final savedApi = prefs.getString('rlrp.apiBaseUrl');
    if (savedNick != null && savedNick.isNotEmpty) _nicknameCtrl.text = savedNick;
    if (savedApi != null && savedApi.isNotEmpty) _apiCtrl.text = savedApi;
    await _updater.refreshLocalStatus();
    await _refreshServers();
    // Auto-check & download game data updates in background if missing or outdated
    _updater.autoCheckAndSync(_apiCtrl.text.trim());
  }

  Future<void> _savePrefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('rlrp.nickname', _nicknameCtrl.text.trim());
    await prefs.setString('rlrp.apiBaseUrl', _apiCtrl.text.trim());
  }

  Future<void> _refreshServers() async {
    setState(() {
      _loadingServers = true;
      _apiError = null;
    });
    try {
      final list = await LauncherApiClient(_apiCtrl.text.trim()).fetchHostedServers();
      if (mounted) setState(() => _servers = list);
    } catch (e) {
      if (mounted) {
        setState(() {
          _servers = const [ServerInfo.fallback];
          _apiError = 'API offline ($e). Default server ready.';
        });
      }
    } finally {
      if (mounted) setState(() => _loadingServers = false);
    }
  }

  Future<void> _playServer(ServerInfo server) async {
    final nick = _nicknameCtrl.text.trim();
    if (nick.length < 3 || nick.length > 24) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Nickname must be 3–24 characters.')),
      );
      return;
    }
    await _savePrefs();
    _samp.connect(
      host: server.ip,
      port: server.port,
      nickname: nick,
      gameDataDir: _updater.gameDataPath,
    );
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GameOverlayScreen(controller: _samp, serverTitle: server.name),
      ),
    );
  }

  @override
  void dispose() {
    _nicknameCtrl.dispose();
    _apiCtrl.dispose();
    _updater.dispose();
    _samp.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 640;
    final body = IndexedStack(
      index: _tabIndex,
      children: [
        _buildPlayTab(),
        const ShopTabView(),
        SettingsTabView(apiController: _apiCtrl, onSaveApi: _savePrefs),
      ],
    );

    return Scaffold(
      backgroundColor: const Color(0xFF070B14),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B1220),
        elevation: 0,
        title: Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: const BoxDecoration(
                color: Color(0xFF38BDF8),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 10),
            const Text(
              'REAL LIFE ROLEPLAY',
              style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1.0, fontSize: 16),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: Color(0xFF38BDF8)),
            onPressed: _loadingServers ? null : _refreshServers,
          ),
        ],
      ),
      body: wide
          ? Row(
              children: [
                NavigationRail(
                  backgroundColor: const Color(0xFF0B1220),
                  selectedIndex: _tabIndex,
                  onDestinationSelected: (i) => setState(() => _tabIndex = i),
                  labelType: NavigationRailLabelType.all,
                  indicatorColor: const Color(0x2A38BDF8),
                  selectedIconTheme: const IconThemeData(color: Color(0xFF38BDF8)),
                  unselectedIconTheme: const IconThemeData(color: Color(0xFF64748B)),
                  selectedLabelTextStyle: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.w700, fontSize: 11),
                  unselectedLabelTextStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                  destinations: const [
                    NavigationRailDestination(icon: Icon(Icons.play_arrow_rounded), label: Text('Play')),
                    NavigationRailDestination(icon: Icon(Icons.shopping_bag_outlined), label: Text('Shop')),
                    NavigationRailDestination(icon: Icon(Icons.settings_outlined), label: Text('Settings')),
                  ],
                ),
                const VerticalDivider(width: 1, color: Colors.white12),
                Expanded(child: body),
              ],
            )
          : body,
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              backgroundColor: const Color(0xFF0B1220),
              indicatorColor: const Color(0x2A38BDF8),
              selectedIndex: _tabIndex,
              onDestinationSelected: (i) => setState(() => _tabIndex = i),
              destinations: const [
                NavigationDestination(icon: Icon(Icons.play_arrow_rounded), label: 'Play'),
                NavigationDestination(icon: Icon(Icons.shopping_bag_outlined), label: 'Shop'),
                NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'Settings'),
              ],
            ),
    );
  }

  Widget _buildPlayTab() {
    final featured = _servers.first;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (_apiError != null)
          Container(
            padding: const EdgeInsets.all(10),
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: Colors.orange.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(_apiError!, style: const TextStyle(color: Colors.orangeAccent, fontSize: 12)),
          ),
        _card(
          title: featured.name,
          subtitle: '${featured.ip}:${featured.port} • ${featured.mode} • ${featured.players}/${featured.maxPlayers}',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _nicknameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nickname (First_Last)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF00A2FF),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('PLAY NOW', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 0.8)),
                onPressed: () => _playServer(featured),
              ),
              const SizedBox(height: 8),
              Text(
                _samp.nativeVersion,
                style: const TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        AnimatedBuilder(
          animation: _updater,
          builder: (context, _) {
            return _card(
              title: 'GAME DATA AUTO-UPDATER',
              subtitle: _updater.status,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LinearProgressIndicator(
                    value: _updater.progress,
                    backgroundColor: Colors.white12,
                    valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF38BDF8)),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF132238)),
                          onPressed: _updater.isSyncing
                              ? null
                              : () async {
                                  await _savePrefs();
                                  await _updater.syncFromApi(_apiCtrl.text.trim());
                                },
                          icon: const Icon(Icons.cloud_download, color: Color(0xFF38BDF8)),
                          label: Text(_updater.isSyncing ? 'SYNCING...' : 'SYNC / UPDATE DATA'),
                        ),
                      ),
                      if (_updater.isSyncing) ...[
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: _updater.cancel,
                          child: const Text('Cancel'),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _card({required String title, required String subtitle, required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          Text(subtitle, style: const TextStyle(color: Colors.white60, fontSize: 12)),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}
