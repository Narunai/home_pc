import 'dart:convert';
import 'package:http/http.dart' as http;

import '../models/connection_config.dart';

class BridgeApi {
  final ConnectionConfig config;

  BridgeApi(this.config);

  Map<String, String> get _headers => {
        'Authorization': 'Bearer ${config.token}',
        'Content-Type': 'application/json',
      };

  Future<bool> checkHealth() async {
    final res = await http
        .get(Uri.parse('${config.httpBaseUrl}/health'))
        .timeout(const Duration(seconds: 5));
    return res.statusCode == 200;
  }

  Future<Map<String, dynamic>> getSystemStatus() async {
    final res = await http
        .get(Uri.parse('${config.httpBaseUrl}/api/system/status'), headers: _headers)
        .timeout(const Duration(seconds: 8));
    _ensureOk(res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<List<Map<String, dynamic>>> getApps() async {
    final res = await http
        .get(Uri.parse('${config.httpBaseUrl}/api/system/apps'), headers: _headers)
        .timeout(const Duration(seconds: 8));
    _ensureOk(res);
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final list = (data['apps'] as List<dynamic>? ?? []);
    return list.cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> launchApp(String appId) async {
    final res = await http
        .post(Uri.parse('${config.httpBaseUrl}/api/system/launch/$appId'), headers: _headers)
        .timeout(const Duration(seconds: 8));
    _ensureOk(res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<List<Map<String, dynamic>>> listProjects({String query = ''}) async {
    final uri = Uri.parse('${config.httpBaseUrl}/api/projects').replace(
      queryParameters: query.trim().isNotEmpty ? {'q': query.trim()} : null,
    );
    final res = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 8));
    _ensureOk(res);
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final list = (data['projects'] as List<dynamic>? ?? []);
    return list.cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> createProject({
    required String name,
    bool initGit = true,
    String? initialPrompt,
  }) async {
    final res = await http
        .post(
          Uri.parse('${config.httpBaseUrl}/api/projects'),
          headers: _headers,
          body: jsonEncode({
            'name': name.trim(),
            'init_git': initGit,
            if (initialPrompt != null && initialPrompt.trim().isNotEmpty)
              'initial_prompt': initialPrompt.trim(),
          }),
        )
        .timeout(const Duration(seconds: 15));
    _ensureOk(res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> getAntigravityStatus() async {
    final res = await http
        .get(Uri.parse('${config.httpBaseUrl}/api/antigravity/status'), headers: _headers)
        .timeout(const Duration(seconds: 8));
    _ensureOk(res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<List<Map<String, dynamic>>> listConversations({String query = ''}) async {
    final uri = Uri.parse('${config.httpBaseUrl}/api/antigravity/conversations').replace(
      queryParameters: query.trim().isNotEmpty ? {'q': query.trim()} : null,
    );
    final res = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 12));
    _ensureOk(res);
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final list = (data['conversations'] as List<dynamic>? ?? []);
    return list.cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> createConversation({
    required String prompt,
    String? title,
    String? projectName,
    String model = 'flash',
  }) async {
    final res = await http
        .post(
          Uri.parse('${config.httpBaseUrl}/api/antigravity/conversations'),
          headers: _headers,
          body: jsonEncode({
            'prompt': prompt,
            if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
            if (projectName != null && projectName.trim().isNotEmpty)
              'project_name': projectName.trim(),
            'model': model,
          }),
        )
        .timeout(const Duration(seconds: 15));
    _ensureOk(res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  void _ensureOk(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('HTTP ${res.statusCode}: ${res.body}');
    }
  }
}
