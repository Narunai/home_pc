import 'package:flutter/material.dart';

import '../models/connection_config.dart';
import '../services/bridge_api.dart';

class SettingsScreen extends StatefulWidget {
  final ConnectionConfig initialConfig;

  const SettingsScreen({super.key, required this.initialConfig});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _hostCtrl;
  late final TextEditingController _portCtrl;
  late final TextEditingController _tokenCtrl;
  bool _testing = false;
  String? _testResult;

  @override
  void initState() {
    super.initState();
    _hostCtrl = TextEditingController(text: widget.initialConfig.host);
    _portCtrl = TextEditingController(text: widget.initialConfig.port.toString());
    _tokenCtrl = TextEditingController(text: widget.initialConfig.token);
  }

  @override
  void dispose() {
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  ConnectionConfig _buildConfig() {
    return ConnectionConfig(
      host: _hostCtrl.text.trim(),
      port: int.tryParse(_portCtrl.text.trim()) ?? 8787,
      token: _tokenCtrl.text.trim(),
    );
  }

  Future<void> _testConnection() async {
    setState(() {
      _testing = true;
      _testResult = null;
    });
    try {
      final api = BridgeApi(_buildConfig());
      final ok = await api.checkHealth();
      if (!mounted) return;
      setState(() => _testResult = ok ? 'Connected successfully!' : 'Server returned non-200');
    } catch (e) {
      if (!mounted) return;
      setState(() => _testResult = 'Failed: $e');
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _save() async {
    final cfg = _buildConfig();
    await cfg.save();
    if (!mounted) return;
    Navigator.of(context).pop(cfg);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('AWS Server Connection Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _hostCtrl,
            decoration: const InputDecoration(
              labelText: 'Server Host / IP (AWS EC2)',
              hintText: 'e.g. 13.212.4.74',
              border: OutlineInputBorder(),
            ),
            keyboardType: TextInputType.url,
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () {
                setState(() {
                  _hostCtrl.text = ConnectionConfig.defaultHost;
                  _portCtrl.text = ConnectionConfig.defaultPort.toString();
                  _tokenCtrl.text = ConnectionConfig.defaultToken;
                  _testResult = null;
                });
              },
              icon: const Icon(Icons.cloud_done_outlined, size: 18),
              label: const Text('Use AWS Default'),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _portCtrl,
            decoration: const InputDecoration(
              labelText: 'Port',
              hintText: '8787',
              border: OutlineInputBorder(),
            ),
            keyboardType: TextInputType.number,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _tokenCtrl,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'API Token (matches server/.env)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _testing ? null : _testConnection,
                  icon: _testing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.network_check),
                  label: const Text('Test'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _save,
                  icon: const Icon(Icons.save),
                  label: const Text('Save'),
                ),
              ),
            ],
          ),
          if (_testResult != null) ...[
            const SizedBox(height: 12),
            Text(_testResult!, style: Theme.of(context).textTheme.bodyMedium),
          ],
        ],
      ),
    );
  }
}
