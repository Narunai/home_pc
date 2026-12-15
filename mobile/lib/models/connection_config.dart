import 'package:shared_preferences/shared_preferences.dart';

class ConnectionConfig {
  final String host;
  final int port;
  final String token;

  const ConnectionConfig({
    this.host = '10.147.20.1',
    this.port = 8787,
    this.token = 'change-me-to-a-strong-token',
  });

  String get httpBaseUrl => 'http://$host:$port';

  Uri streamWsUri({
    int fps = 20,
    int quality = 60,
    double scale = 0.75,
  }) {
    return Uri(
      scheme: 'ws',
      host: host,
      port: port,
      path: '/ws/stream',
      queryParameters: {
        'token': token,
        'fps': fps.toString(),
        'quality': quality.toString(),
        'scale': scale.toStringAsFixed(2),
      },
    );
  }

  ConnectionConfig copyWith({String? host, int? port, String? token}) {
    return ConnectionConfig(
      host: host ?? this.host,
      port: port ?? this.port,
      token: token ?? this.token,
    );
  }

  static const _kHost = 'zt_host';
  static const _kPort = 'zt_port';
  static const _kToken = 'api_token';

  static Future<ConnectionConfig> load() async {
    final prefs = await SharedPreferences.getInstance();
    return ConnectionConfig(
      host: prefs.getString(_kHost) ?? '10.147.20.1',
      port: prefs.getInt(_kPort) ?? 8787,
      token: prefs.getString(_kToken) ?? 'change-me-to-a-strong-token',
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kHost, host);
    await prefs.setInt(_kPort, port);
    await prefs.setString(_kToken, token);
  }
}
