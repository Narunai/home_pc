import 'package:shared_preferences/shared_preferences.dart';

class ConnectionConfig {
  static const defaultHost = String.fromEnvironment(
    'DEFAULT_HOST',
    defaultValue: '13.212.4.74',
  );
  static const defaultPort = int.fromEnvironment(
    'DEFAULT_PORT',
    defaultValue: 8787,
  );
  static const defaultToken = String.fromEnvironment(
    'DEFAULT_TOKEN',
    defaultValue: 'homepc-8787-zt',
  );

  final String host;
  final int port;
  final String token;

  const ConnectionConfig({
    this.host = defaultHost,
    this.port = defaultPort,
    this.token = defaultToken,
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

  Uri phoneMirrorPushWsUri() {
    return Uri(
      scheme: 'ws',
      host: host,
      port: port,
      path: '/ws/phone-mirror/push',
      queryParameters: {'token': token},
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

  static const _legacyZeroTierHosts = {'10.96.111.165', '10.147.20.1'};

  static Future<ConnectionConfig> load() async {
    final prefs = await SharedPreferences.getInstance();
    var host = prefs.getString(_kHost) ?? defaultHost;
    if (_legacyZeroTierHosts.contains(host.trim())) {
      host = defaultHost;
      await prefs.setString(_kHost, host);
    }
    return ConnectionConfig(
      host: host,
      port: prefs.getInt(_kPort) ?? defaultPort,
      token: prefs.getString(_kToken) ?? defaultToken,
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kHost, host);
    await prefs.setInt(_kPort, port);
    await prefs.setString(_kToken, token);
  }
}
