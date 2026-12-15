import 'package:flutter/material.dart';

import 'models/connection_config.dart';
import 'screens/antigravity_tab.dart';
import 'screens/pc_dashboard_tab.dart';
import 'screens/phone_share_tab.dart';
import 'screens/remote_screen_tab.dart';
import 'screens/settings_screen.dart';

void main() {
  runApp(const HomePcApp());
}

class HomePcApp extends StatelessWidget {
  const HomePcApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Home PC Remote',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.tealAccent,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const HomeShell(),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  bool _remoteFullscreen = false;
  ConnectionConfig _config = const ConnectionConfig();

  @override
  void initState() {
    super.initState();
    _loadConfig();
  }

  Future<void> _loadConfig() async {
    final cfg = await ConnectionConfig.load();
    if (!mounted) return;
    setState(() => _config = cfg);
  }

  Future<void> _openSettings() async {
    final updated = await Navigator.of(context).push<ConnectionConfig>(
      MaterialPageRoute(
        builder: (_) => SettingsScreen(initialConfig: _config),
      ),
    );
    if (updated != null && mounted) {
      setState(() => _config = updated);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tabs = [
      RemoteScreenTab(
        key: ValueKey('remote-${_config.host}-${_config.port}'),
        config: _config,
        onFullscreenChanged: (fs) {
          if (mounted) setState(() => _remoteFullscreen = fs);
        },
      ),
      PhoneShareTab(key: ValueKey('share-${_config.host}-${_config.port}'), config: _config),
      AntigravityTab(key: ValueKey('ag-${_config.host}-${_config.port}'), config: _config),
      PcDashboardTab(key: ValueKey('pc-${_config.host}-${_config.port}'), config: _config),
    ];

    final hideChrome = _index == 0 && _remoteFullscreen;

    return Scaffold(
      appBar: hideChrome
          ? null
          : AppBar(
              title: Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF0D253F), Color(0xFF14B8A6)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.auto_awesome, size: 18, color: Colors.white),
                  ),
                  const SizedBox(width: 10),
                  const Text('Home PC Remote'),
                ],
              ),
              actions: [
                IconButton(
                  tooltip: 'ZeroTier Settings',
                  icon: const Icon(Icons.settings),
                  onPressed: _openSettings,
                ),
              ],
            ),
      body: tabs[_index],
      bottomNavigationBar: hideChrome
          ? null
          : NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: (i) => setState(() {
                _index = i;
                if (i != 0) _remoteFullscreen = false;
              }),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.touch_app_outlined),
                  selectedIcon: Icon(Icons.touch_app),
                  label: 'Remote',
                ),
                NavigationDestination(
                  icon: Icon(Icons.screen_share_outlined),
                  selectedIcon: Icon(Icons.screen_share),
                  label: 'แชร์จอ',
                ),
                NavigationDestination(
                  icon: Icon(Icons.auto_awesome_outlined),
                  selectedIcon: Icon(Icons.auto_awesome),
                  label: 'Antigravity',
                ),
                NavigationDestination(
                  icon: Icon(Icons.computer_outlined),
                  selectedIcon: Icon(Icons.computer),
                  label: 'PC',
                ),
              ],
            ),
    );
  }
}
