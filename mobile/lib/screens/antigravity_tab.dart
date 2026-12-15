import 'package:flutter/material.dart';

import '../models/connection_config.dart';
import '../services/bridge_api.dart';

class AntigravityTab extends StatefulWidget {
  final ConnectionConfig config;

  const AntigravityTab({super.key, required this.config});

  @override
  State<AntigravityTab> createState() => _AntigravityTabState();
}

class _AntigravityTabState extends State<AntigravityTab> {
  final _promptCtrl = TextEditingController();
  bool _loading = false;
  bool _sending = false;
  bool _configured = false;
  String? _hint;
  String? _error;
  List<Map<String, dynamic>> _conversations = [];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _promptCtrl.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final api = BridgeApi(widget.config);
    try {
      final st = await api.getAntigravityStatus();
      final configured = st['configured'] == true;
      List<Map<String, dynamic>> list = [];
      if (configured) {
        list = await api.listConversations();
      }
      if (!mounted) return;
      setState(() {
        _configured = configured;
        _hint = st['hint'] as String?;
        _conversations = list;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _sendPrompt() async {
    final prompt = _promptCtrl.text.trim();
    if (prompt.isEmpty) return;
    setState(() => _sending = true);
    try {
      await BridgeApi(widget.config).createConversation(prompt: prompt);
      _promptCtrl.clear();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sent prompt to Antigravity!')),
      );
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (_error != null)
          MaterialBanner(
            content: Text(_error!),
            actions: [
              TextButton(onPressed: _refresh, child: const Text('Retry')),
            ],
          ),
        if (!_configured && _error == null && !_loading)
          Card(
            margin: const EdgeInsets.all(12),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.info_outline, color: Colors.amber),
                      SizedBox(width: 8),
                      Text('Antigravity Bridge Not Linked Yet'),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(_hint ?? 'Launch server/.venv inside Antigravity terminal or set .env.'),
                ],
              ),
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: _loading && _conversations.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : _conversations.isEmpty
                    ? ListView(
                        children: const [
                          SizedBox(height: 80),
                          Center(child: Text('No conversations found. Pull to refresh.')),
                        ],
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(12),
                        itemCount: _conversations.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, idx) {
                          final conv = _conversations[idx];
                          final annotations = conv['annotations'] as Map<String, dynamic>? ?? {};
                          final state = conv['state'] as Map<String, dynamic>? ?? {};
                          final title = (annotations['title'] as String?)?.isNotEmpty == true
                              ? annotations['title'] as String
                              : (state['summary'] as String? ?? conv['id']?.toString() ?? 'Untitled');
                          final runState = state['runState'] as String? ?? 'RUN_STATE_IDLE';
                          final isRunning = runState.contains('RUNNING');

                          return Card(
                            child: ListTile(
                              leading: Icon(
                                isRunning ? Icons.autorenew : Icons.chat_bubble_outline,
                                color: isRunning ? Colors.greenAccent : Colors.blueGrey,
                              ),
                              title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
                              subtitle: Text(runState.replaceFirst('RUN_STATE_', '')),
                            ),
                          );
                        },
                      ),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _promptCtrl,
                    minLines: 1,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      hintText: 'Send a new prompt to Antigravity...',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: (_sending || !_configured) ? null : _sendPrompt,
                  child: _sending
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.send),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
