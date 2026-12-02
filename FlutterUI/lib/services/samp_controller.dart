import 'dart:async';
import 'dart:ffi';
import 'package:flutter/foundation.dart';
import '../ffi/samp_bindings.dart';
import '../models/samp_models.dart';

class SampController extends ChangeNotifier {
  SampController() {
    _ffi = SampFfiBindings.tryLoad();
  }

  SampFfiBindings? _ffi;
  Pointer<Void>? _handle;
  Timer? _pollTimer;

  bool get nativeCoreLoaded => _ffi != null;
  String get nativeVersion => _ffi?.version ?? 'Native FFI library not loaded (UI preview mode)';

  bool connected = false;
  bool spawned = false;
  bool running = false;
  String phase = 'idle';
  String statusMessage = 'Ready to connect.';
  int ping = 0;
  int remotePlayers = 0;
  int vehicles = 0;

  final List<ChatLine> chatLines = [];
  SampDialogData? activeDialog;
  HudState hud = const HudState();
  List<ScoreboardEntry> scoreboard = const [];
  bool showScoreboard = false;
  bool showPassengerButton = false;
  bool showLockButton = false;
  String? latestCefPayload;

  void initCore(String gameDataDir) {
    if (_ffi == null || _handle != null) return;
    _handle = _ffi!.create(gameDataDir);
  }

  void connect({
    required String host,
    required int port,
    required String nickname,
    String password = '',
    required String gameDataDir,
  }) {
    if (_ffi == null) {
      statusMessage = 'Native samp_core library not found next to app binary.';
      chatLines.add(const ChatLine(rgba: 0xFF6666FF, text: 'Native samp_core FFI library is not loaded.'));
      notifyListeners();
      return;
    }
    initCore(gameDataDir);
    if (_handle == null) return;

    running = _ffi!.connect(_handle!, host, port, nickname, password);
    if (running) {
      statusMessage = 'Connecting to $host:$port...';
      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(const Duration(milliseconds: 16), (_) => _pump());
    }
    notifyListeners();
  }

  void disconnect() {
    _pollTimer?.cancel();
    _pollTimer = null;
    if (_ffi != null && _handle != null) {
      _ffi!.disconnect(_handle!);
    }
    running = false;
    connected = false;
    spawned = false;
    activeDialog = null;
    phase = 'disconnected';
    statusMessage = 'Disconnected.';
    notifyListeners();
  }

  void sendChatOrCommand(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty || _ffi == null || _handle == null) return;
    _ffi!.sendChatOrCommand(_handle!, trimmed);
  }

  void respondDialog({required int buttonId, int listItem = -1, String input = ''}) {
    final dlg = activeDialog;
    activeDialog = null;
    notifyListeners();
    if (dlg != null && _ffi != null && _handle != null) {
      _ffi!.sendDialogResponse(_handle!, dlg.id, buttonId, listItem, input);
    }
  }

  void toggleScoreboard() {
    showScoreboard = !showScoreboard;
    if (showScoreboard && _ffi != null && _handle != null) {
      _ffi!.requestScoreboard(_handle!);
    }
    notifyListeners();
  }

  void toggleVehicleLock() {
    if (_ffi != null && _handle != null) _ffi!.toggleVehicleLock(_handle!);
  }

  void enterAsPassenger() {
    if (_ffi != null && _handle != null) _ffi!.enterAsPassenger(_handle!);
  }

  void selectWeapon(int weaponId) {
    if (_ffi != null && _handle != null) _ffi!.selectWeapon(_handle!, weaponId);
  }

  void _pump() {
    final ffi = _ffi;
    final handle = _handle;
    if (ffi == null || handle == null) return;

    ffi.tick(handle);
    var changed = false;
    while (true) {
      final ev = ffi.pollEvent(handle);
      if (ev == null) break;
      applyEventJson(ev);
      changed = true;
    }
    final stillRunning = ffi.isRunning(handle);
    if (stillRunning != running) {
      running = stillRunning;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  @visibleForTesting
  void applyEventJson(Map<String, dynamic> ev) {
    final type = ev['type']?.toString();
    switch (type) {
      case 'status':
        phase = (ev['phase'] ?? 'idle').toString();
        statusMessage = (ev['message'] ?? '').toString();
        connected = ev['connected'] == true;
        spawned = ev['spawned'] == true;
        ping = (ev['ping'] as num?)?.toInt() ?? ping;
        remotePlayers = (ev['remotePlayers'] as num?)?.toInt() ?? remotePlayers;
        vehicles = (ev['vehicles'] as num?)?.toInt() ?? vehicles;
        break;

      case 'chat':
        chatLines.add(ChatLine(
          rgba: (ev['rgba'] as num?)?.toInt() ?? 0xFFFFFFFF,
          text: (ev['text'] ?? '').toString(),
        ));
        if (chatLines.length > 100) chatLines.removeAt(0);
        break;

      case 'dialog_show':
        activeDialog = SampDialogData(
          id: (ev['id'] as num?)?.toInt() ?? -1,
          style: (ev['style'] as num?)?.toInt() ?? 0,
          title: (ev['title'] ?? '').toString(),
          info: (ev['info'] ?? '').toString(),
          button1: (ev['button1'] ?? 'OK').toString(),
          button2: (ev['button2'] ?? '').toString(),
        );
        break;

      case 'dialog_hide':
        activeDialog = null;
        break;

      case 'hud':
        hud = HudState(
          visible: ev['visible'] == true,
          hp: (ev['hp'] as num?)?.toInt() ?? hud.hp,
          armour: (ev['armour'] as num?)?.toInt() ?? hud.armour,
          hunger: (ev['hunger'] as num?)?.toInt() ?? hud.hunger,
          money: (ev['money'] as num?)?.toInt() ?? hud.money,
          weaponId: (ev['weaponId'] as num?)?.toInt() ?? hud.weaponId,
          ammo: (ev['ammo'] as num?)?.toInt() ?? hud.ammo,
        );
        break;

      case 'scoreboard':
        final list = (ev['players'] as List<dynamic>? ?? []);
        scoreboard = list.whereType<Map<String, dynamic>>().map((p) {
          return ScoreboardEntry(
            id: (p['id'] as num?)?.toInt() ?? 0,
            name: (p['name'] ?? '').toString(),
            score: (p['score'] as num?)?.toInt() ?? 0,
            ping: (p['ping'] as num?)?.toInt() ?? 0,
            rgba: (p['rgba'] as num?)?.toInt() ?? 0xFFFFFFFF,
          );
        }).toList();
        break;

      case 'vehicle_buttons':
        showPassengerButton = ev['passenger'] == true;
        showLockButton = ev['lock'] == true;
        break;

      case 'cef':
        latestCefPayload = (ev['payload'] ?? '').toString();
        break;
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    if (_ffi != null && _handle != null) {
      _ffi!.destroy(_handle!);
      _handle = null;
    }
    super.dispose();
  }
}
