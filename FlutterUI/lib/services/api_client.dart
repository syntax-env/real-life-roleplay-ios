import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/samp_models.dart';

class LauncherApiClient {
  LauncherApiClient(String baseUrl) : baseUrl = baseUrl.replaceAll(RegExp(r'/+$'), '');

  final String baseUrl;

  Future<List<ServerInfo>> fetchHostedServers() async {
    final res = await http
        .get(Uri.parse('$baseUrl/api/hosted'))
        .timeout(const Duration(seconds: 8));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('HTTP ${res.statusCode}');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final list = (data['servers'] ?? data['hosted'] ?? []) as List<dynamic>;
    final servers = list
        .whereType<Map<String, dynamic>>()
        .map(ServerInfo.fromJson)
        .toList();
    return servers.isEmpty ? const [ServerInfo.fallback] : servers;
  }

  Future<Map<String, dynamic>> fetchManifestVersion() async {
    final res = await http
        .get(Uri.parse('$baseUrl/api/files/version'))
        .timeout(const Duration(seconds: 5));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('HTTP ${res.statusCode}');
    }
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<({String revision, List<ManifestFile> files})> fetchManifest() async {
    final res = await http
        .get(Uri.parse('$baseUrl/api/files'))
        .timeout(const Duration(seconds: 120));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Manifest HTTP ${res.statusCode}');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (data['data_ready'] == false || data['ok'] == false) {
      throw Exception((data['message'] ?? 'Game data unavailable on API').toString());
    }
    final rawFiles = (data['files'] as List<dynamic>? ?? []);
    final files = rawFiles
        .whereType<Map<String, dynamic>>()
        .map(ManifestFile.fromJson)
        .where((f) => f.path.isNotEmpty && f.url.isNotEmpty)
        .toList();
    return (revision: (data['revision'] ?? '').toString(), files: files);
  }
}
