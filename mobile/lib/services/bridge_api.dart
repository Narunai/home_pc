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

  Future<Map<String, dynamic>> listConversationsFull({
    String query = '',
    String project = '',
    String status = '',
    int pageSize = 60,
  }) async {
    final params = <String, String>{
      'page_size': pageSize.toString(),
      if (query.trim().isNotEmpty) 'q': query.trim(),
      if (project.trim().isNotEmpty) 'project': project.trim(),
      if (status.trim().isNotEmpty) 'status': status.trim(),
    };
    final uri = Uri.parse('${config.httpBaseUrl}/api/antigravity/conversations')
        .replace(queryParameters: params);
    final res = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 12));
    _ensureOk(res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> getConversationMessages(
    String conversationId, {
    int limit = 150,
  }) async {
    final uri = Uri.parse(
      '${config.httpBaseUrl}/api/antigravity/conversations/$conversationId/messages',
    ).replace(queryParameters: {'limit': limit.toString()});
    final res = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 12));
    _ensureOk(res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> updateConversation(
    String conversationId, {
    String? title,
    bool? pinned,
    bool? starred,
    bool? archived,
  }) async {
    final res = await http
        .patch(
          Uri.parse('${config.httpBaseUrl}/api/antigravity/conversations/$conversationId'),
          headers: _headers,
          body: jsonEncode({
            'title': ?title,
            'pinned': ?pinned,
            'starred': ?starred,
            'archived': ?archived,
          }),
        )
        .timeout(const Duration(seconds: 10));
    _ensureOk(res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> createConversation({
    required String prompt,
    String? title,
    String? projectName,
    String? projectId,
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
            if (projectId != null && projectId.trim().isNotEmpty)
              'project_id': projectId.trim(),
            'model': model,
          }),
        )
        .timeout(const Duration(seconds: 15));
    _ensureOk(res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> getWebRTCConfig() async {
    final res = await http
        .get(Uri.parse('${config.httpBaseUrl}/api/webrtc/config'), headers: _headers)
        .timeout(const Duration(seconds: 6));
    _ensureOk(res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> sendWebRTCOffer({
    required String sdp,
    required String type,
    int fps = 30,
    double scale = 1.0,
  }) async {
    final res = await http
        .post(
          Uri.parse('${config.httpBaseUrl}/api/webrtc/offer'),
          headers: _headers,
          body: jsonEncode({
            'sdp': sdp,
            'type': type,
            'fps': fps,
            'scale': scale,
          }),
        )
        .timeout(const Duration(seconds: 12));
    _ensureOk(res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  void _ensureOk(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('HTTP ${res.statusCode}: ${res.body}');
    }
  }
}
