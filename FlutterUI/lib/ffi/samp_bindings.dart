import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';

typedef _VersionC = Pointer<Utf8> Function();
typedef _VersionDart = Pointer<Utf8> Function();

typedef _CreateC = Pointer<Void> Function(Pointer<Utf8>);
typedef _CreateDart = Pointer<Void> Function(Pointer<Utf8>);

typedef _DestroyC = Void Function(Pointer<Void>);
typedef _DestroyDart = void Function(Pointer<Void>);

typedef _ConnectC = Bool Function(
    Pointer<Void>, Pointer<Utf8>, Uint16, Pointer<Utf8>, Pointer<Utf8>);
typedef _ConnectDart = bool Function(
    Pointer<Void>, Pointer<Utf8>, int, Pointer<Utf8>, Pointer<Utf8>);

typedef _DisconnectC = Void Function(Pointer<Void>);
typedef _DisconnectDart = void Function(Pointer<Void>);

typedef _BoolHandleC = Bool Function(Pointer<Void>);
typedef _BoolHandleDart = bool Function(Pointer<Void>);

typedef _VoidHandleC = Void Function(Pointer<Void>);
typedef _VoidHandleDart = void Function(Pointer<Void>);

typedef _SendStrC = Bool Function(Pointer<Void>, Pointer<Utf8>);
typedef _SendStrDart = bool Function(Pointer<Void>, Pointer<Utf8>);

typedef _SendDialogC = Bool Function(
    Pointer<Void>, Int16, Uint8, Int16, Pointer<Utf8>);
typedef _SendDialogDart = bool Function(
    Pointer<Void>, int, int, int, Pointer<Utf8>);

typedef _SelectWeaponC = Bool Function(Pointer<Void>, Uint8);
typedef _SelectWeaponDart = bool Function(Pointer<Void>, int);

typedef _PollEventC = Int32 Function(Pointer<Void>, Pointer<Utf8>, Int32);
typedef _PollEventDart = int Function(Pointer<Void>, Pointer<Utf8>, int);

class SampFfiBindings {
  SampFfiBindings._(DynamicLibrary lib)
      : _version = lib.lookupFunction<_VersionC, _VersionDart>('samp_core_version'),
        _create = lib.lookupFunction<_CreateC, _CreateDart>('samp_create'),
        _destroy = lib.lookupFunction<_DestroyC, _DestroyDart>('samp_destroy'),
        _connect = lib.lookupFunction<_ConnectC, _ConnectDart>('samp_connect'),
        _disconnect = lib.lookupFunction<_DisconnectC, _DisconnectDart>('samp_disconnect'),
        _isRunning = lib.lookupFunction<_BoolHandleC, _BoolHandleDart>('samp_is_running'),
        _tick = lib.lookupFunction<_VoidHandleC, _VoidHandleDart>('samp_tick'),
        _sendChat = lib.lookupFunction<_SendStrC, _SendStrDart>('samp_send_chat'),
        _sendCommand = lib.lookupFunction<_SendStrC, _SendStrDart>('samp_send_command'),
        _sendDialogResponse = lib.lookupFunction<_SendDialogC, _SendDialogDart>('samp_send_dialog_response'),
        _requestSpawn = lib.lookupFunction<_BoolHandleC, _BoolHandleDart>('samp_request_spawn'),
        _requestScoreboard = lib.lookupFunction<_BoolHandleC, _BoolHandleDart>('samp_request_scoreboard'),
        _sendCefEvent = lib.lookupFunction<_SendStrC, _SendStrDart>('samp_send_cef_event'),
        _selectWeapon = lib.lookupFunction<_SelectWeaponC, _SelectWeaponDart>('samp_select_weapon'),
        _toggleVehicleLock = lib.lookupFunction<_BoolHandleC, _BoolHandleDart>('samp_toggle_vehicle_lock'),
        _enterAsPassenger = lib.lookupFunction<_BoolHandleC, _BoolHandleDart>('samp_enter_as_passenger'),
        _pollEventJson = lib.lookupFunction<_PollEventC, _PollEventDart>('samp_poll_event_json');

  static SampFfiBindings? tryLoad() {
    try {
      final DynamicLibrary lib;
      if (Platform.isAndroid || Platform.isLinux) {
        lib = DynamicLibrary.open('libreal_life_core.so');
      } else if (Platform.isWindows) {
        lib = DynamicLibrary.open('real_life_core.dll');
      } else if (Platform.isMacOS) {
        lib = DynamicLibrary.open('libreal_life_core.dylib');
      } else if (Platform.isIOS) {
        lib = DynamicLibrary.process();
      } else {
        return null;
      }
      return SampFfiBindings._(lib);
    } catch (_) {
      return null;
    }
  }

  final _VersionDart _version;
  final _CreateDart _create;
  final _DestroyDart _destroy;
  final _ConnectDart _connect;
  final _DisconnectDart _disconnect;
  final _BoolHandleDart _isRunning;
  final _VoidHandleDart _tick;
  final _SendStrDart _sendChat;
  final _SendStrDart _sendCommand;
  final _SendDialogDart _sendDialogResponse;
  final _BoolHandleDart _requestSpawn;
  final _BoolHandleDart _requestScoreboard;
  final _SendStrDart _sendCefEvent;
  final _SelectWeaponDart _selectWeapon;
  final _BoolHandleDart _toggleVehicleLock;
  final _BoolHandleDart _enterAsPassenger;
  final _PollEventDart _pollEventJson;

  String get version => _version().toDartString();

  Pointer<Void> create(String gameDataDir) {
    final p = gameDataDir.toNativeUtf8();
    try {
      return _create(p);
    } finally {
      calloc.free(p);
    }
  }

  void destroy(Pointer<Void> handle) => _destroy(handle);

  bool connect(Pointer<Void> handle, String host, int port, String nickname, String password) {
    final h = host.toNativeUtf8();
    final n = nickname.toNativeUtf8();
    final pw = password.toNativeUtf8();
    try {
      return _connect(handle, h, port, n, pw);
    } finally {
      calloc.free(h);
      calloc.free(n);
      calloc.free(pw);
    }
  }

  void disconnect(Pointer<Void> handle) => _disconnect(handle);
  bool isRunning(Pointer<Void> handle) => _isRunning(handle);
  void tick(Pointer<Void> handle) => _tick(handle);

  bool sendChatOrCommand(Pointer<Void> handle, String text) {
    final p = text.toNativeUtf8();
    try {
      return text.startsWith('/') ? _sendCommand(handle, p) : _sendChat(handle, p);
    } finally {
      calloc.free(p);
    }
  }

  bool sendDialogResponse(
    Pointer<Void> handle,
    int dialogId,
    int buttonId,
    int listItem,
    String inputText,
  ) {
    final p = inputText.toNativeUtf8();
    try {
      return _sendDialogResponse(handle, dialogId, buttonId, listItem, p);
    } finally {
      calloc.free(p);
    }
  }

  bool requestSpawn(Pointer<Void> handle) => _requestSpawn(handle);
  bool requestScoreboard(Pointer<Void> handle) => _requestScoreboard(handle);
  bool selectWeapon(Pointer<Void> handle, int weaponId) => _selectWeapon(handle, weaponId);
  bool toggleVehicleLock(Pointer<Void> handle) => _toggleVehicleLock(handle);
  bool enterAsPassenger(Pointer<Void> handle) => _enterAsPassenger(handle);

  bool sendCefEvent(Pointer<Void> handle, String payload) {
    final p = payload.toNativeUtf8();
    try {
      return _sendCefEvent(handle, p);
    } finally {
      calloc.free(p);
    }
  }

  Map<String, dynamic>? pollEvent(Pointer<Void> handle) {
    const cap = 16384;
    final buf = calloc<Uint8>(cap);
    try {
      final n = _pollEventJson(handle, buf.cast<Utf8>(), cap);
      if (n <= 0) return null;
      final raw = buf.cast<Utf8>().toDartString(length: n);
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } finally {
      calloc.free(buf);
    }
  }
}
