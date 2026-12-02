import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/samp_models.dart';
import 'api_client.dart';

class GameDataUpdater extends ChangeNotifier {
  bool isSyncing = false;
  bool dataReady = false;
  double progress = 0.0;
  String status = 'Idle';
  String? installedRevision;
  String gameDataPath = '';
  bool _cancelRequested = false;

  Future<Directory> _resolveDataDir() async {
    final base = await getApplicationSupportDirectory();
    // Match ZonaApplePathRedirect.mm (<ApplicationSupport>/ZonaApple/GameData) on iOS
    final sub = Platform.isIOS ? 'ZonaApple' : 'RealLifeRoleplay';
    final dir = Directory(p.join(base.path, sub, 'GameData'));
    if (!await dir.exists()) await dir.create(recursive: true);
    gameDataPath = dir.path;
    return dir;
  }

  String get _readyMarkerName => Platform.isIOS ? '.zonaapple_ready.json' : '.rlrp_ready.json';

  Future<void> refreshLocalStatus() async {
    final dir = await _resolveDataDir();
    final marker = File(p.join(dir.path, _readyMarkerName));
    if (await marker.exists()) {
      try {
        final json = jsonDecode(await marker.readAsString()) as Map<String, dynamic>;
        installedRevision = (json['revision'] ?? '').toString();
        dataReady = true;
        status = 'Game data ready (rev. ${installedRevision!.isEmpty ? "local" : installedRevision!.substring(0, installedRevision!.length.clamp(0, 10))})';
      } catch (_) {
        dataReady = false;
      }
    } else {
      dataReady = false;
      status = 'Game data not downloaded yet.';
    }
    notifyListeners();
  }

  /// Automatically checks /api/files/version and triggers delta sync if missing or outdated.
  Future<void> autoCheckAndSync(String apiBaseUrl) async {
    if (isSyncing) return;
    await refreshLocalStatus();
    try {
      final api = LauncherApiClient(apiBaseUrl);
      final info = await api.fetchManifestVersion();
      final remoteRev = (info['revision'] ?? '').toString();
      final remoteReady = info['data_ready'] != false;
      if (!remoteReady || remoteRev.isEmpty) return;
      final needsUpdate = !dataReady || installedRevision == null || installedRevision != remoteRev;
      if (needsUpdate) {
        await syncFromApi(apiBaseUrl);
      }
    } catch (_) {
      if (!dataReady) {
        await syncFromApi(apiBaseUrl);
      }
    }
  }

  void cancel() {
    _cancelRequested = true;
  }

  Future<bool> syncFromApi(String apiBaseUrl) async {
    if (isSyncing) return false;
    isSyncing = true;
    _cancelRequested = false;
    progress = 0.0;
    status = 'Connecting to update API...';
    notifyListeners();

    final client = http.Client();
    try {
      final dir = await _resolveDataDir();
      final api = LauncherApiClient(apiBaseUrl);
      final manifest = await api.fetchManifest();
      if (manifest.files.isEmpty) {
        throw Exception('API manifest is empty.');
      }

      // Check which files need download (enables automatic resume + delta updates).
      final pending = <ManifestFile>[];
      var totalBytes = 0;
      for (var i = 0; i < manifest.files.length; i++) {
        if (_cancelRequested) throw Exception('Cancelled');
        final f = manifest.files[i];
        if (i % 20 == 0) {
          progress = 0.05 * ((i + 1) / manifest.files.length);
          status = 'Checking files (${i + 1}/${manifest.files.length})...';
          notifyListeners();
        }
        final local = _safeFile(dir, f.path);
        if (!await _matchesLocal(local, f)) {
          pending.add(f);
          totalBytes += f.size > 0 ? f.size : 1;
        }
      }

      if (totalBytes <= 0) totalBytes = 1;
      var downloadedBytes = 0;

      for (var i = 0; i < pending.length; i++) {
        if (_cancelRequested) throw Exception('Cancelled');
        final f = pending[i];
        final dest = _safeFile(dir, f.path);
        await dest.parent.create(recursive: true);

        await _downloadFileWithRetry(
          client,
          f,
          dest,
          onBytes: (currentFileBytes) {
            final nowBytes = (downloadedBytes + currentFileBytes).clamp(0, totalBytes);
            progress = 0.05 + 0.95 * (nowBytes / totalBytes);
            final mbNow = (nowBytes / (1024 * 1024)).toStringAsFixed(1);
            final mbTot = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
            status = 'Downloading ${p.basename(f.path)} (${i + 1}/${pending.length}) • $mbNow / $mbTot MB';
            notifyListeners();
          },
        );
        downloadedBytes += f.size > 0 ? f.size : 1;
      }

      final marker = File(p.join(dir.path, _readyMarkerName));
      await marker.writeAsString(jsonEncode({
        'revision': manifest.revision,
        'files': manifest.files.length,
        'verified_at': DateTime.now().toIso8601String(),
      }));

      installedRevision = manifest.revision;
      dataReady = true;
      progress = 1.0;
      status = 'Game data ready (${manifest.files.length} files verified).';
      return true;
    } catch (e) {
      status = 'Update failed: $e';
      return false;
    } finally {
      client.close();
      isSyncing = false;
      notifyListeners();
    }
  }

  File _safeFile(Directory root, String relativePath) {
    final normalized = relativePath.replaceAll('\\', '/');
    if (normalized.startsWith('/') || normalized.split('/').contains('..')) {
      throw Exception('Unsafe manifest path: $relativePath');
    }
    return File(p.joinAll([root.path, ...normalized.split('/')]));
  }

  Future<bool> _matchesLocal(File file, ManifestFile expected) async {
    if (!await file.exists()) return false;
    if (expected.size > 0 && await file.length() != expected.size) return false;
    if (expected.sha256.length == 64) {
      final digest = await sha256.bind(file.openRead()).first;
      return digest.toString().toLowerCase() == expected.sha256;
    }
    return true;
  }

  Future<void> _downloadFileWithRetry(
    http.Client client,
    ManifestFile file,
    File dest, {
    required void Function(int bytesWritten) onBytes,
  }) async {
    Object? lastError;
    for (var attempt = 1; attempt <= 3; attempt++) {
      try {
        final req = http.Request('GET', Uri.parse(file.url));
        final res = await client.send(req).timeout(const Duration(seconds: 120));
        if (res.statusCode < 200 || res.statusCode >= 300) {
          throw Exception('HTTP ${res.statusCode} on ${file.path}');
        }
        final staging = File('${dest.path}.rlrp-dl');
        final sink = staging.openWrite();
        var written = 0;
        var lastEmit = DateTime.fromMillisecondsSinceEpoch(0);
        try {
          await for (final chunk in res.stream) {
            if (_cancelRequested) throw Exception('Cancelled');
            sink.add(chunk);
            written += chunk.length;
            final now = DateTime.now();
            if (now.difference(lastEmit).inMilliseconds >= 120) {
              lastEmit = now;
              onBytes(written);
            }
          }
          await sink.flush();
        } finally {
          await sink.close();
        }

        if (!await _matchesLocal(staging, file)) {
          if (await staging.exists()) await staging.delete();
          throw Exception('SHA-256/size mismatch on ${file.path}');
        }
        if (await dest.exists()) await dest.delete();
        await staging.rename(dest.path);
        onBytes(written);
        return;
      } catch (e) {
        lastError = e;
        if (_cancelRequested || attempt == 3) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 600 * attempt));
      }
    }
    throw lastError ?? Exception('Failed downloading ${file.path}');
  }
}
