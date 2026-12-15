import 'package:flutter/material.dart';

import '../models/connection_config.dart';
import '../services/bridge_api.dart';

class PcDashboardTab extends StatefulWidget {
  final ConnectionConfig config;

  const PcDashboardTab({super.key, required this.config});

  @override
  State<PcDashboardTab> createState() => _PcDashboardTabState();
}

class _PcDashboardTabState extends State<PcDashboardTab> {
  bool _loading = false;
  String? _error;
  Map<String, dynamic>? _status;
  List<Map<String, dynamic>> _apps = [];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final api = BridgeApi(widget.config);
    try {
      final results = await Future.wait([
        api.getSystemStatus(),
        api.getApps(),
      ]);
      if (!mounted) return;
      setState(() {
        _status = results[0] as Map<String, dynamic>;
        _apps = results[1] as List<Map<String, dynamic>>;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _launch(String appId, String appName) async {
    try {
      await BridgeApi(widget.config).launchApp(appId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Launched $appName')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Launch failed: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (_error != null)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(_error!),
              ),
            ),
          if (_loading && _status == null)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (_status != null) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_status!['hostname']} (${_status!['os']})',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    _metricRow('CPU', (_status!['cpu_percent'] as num).toDouble()),
                    const SizedBox(height: 8),
                    _metricRow(
                      'RAM (${_status!['ram_used_gb']} / ${_status!['ram_total_gb']} GB)',
                      (_status!['ram_percent'] as num).toDouble(),
                    ),
                    const SizedBox(height: 8),
                    _metricRow(
                      'Disk (${_status!['disk_free_gb']} GB free)',
                      (_status!['disk_percent'] as num).toDouble(),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'ZeroTier IPs: ${(_status!['zerotier_ips'] as List).join(', ').isEmpty ? 'Not detected' : (_status!['zerotier_ips'] as List).join(', ')}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text('Quick Launch Apps', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            ..._apps.map(
              (app) => Card(
                child: ListTile(
                  leading: const Icon(Icons.rocket_launch_outlined),
                  title: Text(app['name']?.toString() ?? app['id'].toString()),
                  subtitle: Text(
                    app['command']?.toString() ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: FilledButton.tonal(
                    onPressed: () => _launch(
                      app['id'].toString(),
                      app['name']?.toString() ?? app['id'].toString(),
                    ),
                    child: const Text('Launch'),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _metricRow(String label, double percent) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label),
            Text('${percent.toStringAsFixed(1)}%'),
          ],
        ),
        const SizedBox(height: 4),
        LinearProgressIndicator(value: (percent / 100.0).clamp(0.0, 1.0)),
      ],
    );
  }
}
