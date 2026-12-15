import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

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
  final _searchCtrl = TextEditingController();
  final stt.SpeechToText _speech = stt.SpeechToText();

  bool _loading = false;
  bool _sending = false;
  bool _configured = false;
  bool _showSearch = false;
  bool _listening = false;

  String? _hint;
  String? _error;
  String? _selectedProject;
  List<Map<String, dynamic>> _projects = [];
  List<Map<String, dynamic>> _conversations = [];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _speech.stop();
    _promptCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final api = BridgeApi(widget.config);
    final q = _searchCtrl.text.trim();
    try {
      final results = await Future.wait([
        api.getAntigravityStatus(),
        api.listProjects(query: q),
      ]);
      final st = results[0] as Map<String, dynamic>;
      final projects = results[1] as List<Map<String, dynamic>>;
      final configured = st['configured'] == true;
      List<Map<String, dynamic>> convs = [];
      if (configured) {
        convs = await api.listConversations(query: q);
      }
      if (!mounted) return;
      setState(() {
        _configured = configured;
        _hint = st['hint'] as String?;
        _projects = projects;
        _conversations = convs;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggleVoiceInput() async {
    if (_listening) {
      await _speech.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }

    final available = await _speech.initialize(
      onStatus: (status) {
        if (status == 'done' || status == 'notListening') {
          if (mounted) setState(() => _listening = false);
        }
      },
      onError: (err) {
        if (!mounted) return;
        setState(() => _listening = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Voice error: ${err.errorMsg}')),
        );
      },
    );

    if (!available) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Speech recognition not available on this device')),
      );
      return;
    }

    setState(() => _listening = true);
    await _speech.listen(
      listenOptions: stt.SpeechListenOptions(localeId: 'th_TH'),
      onResult: (result) {
        if (!mounted) return;
        setState(() {
          _promptCtrl.text = result.recognizedWords;
          _promptCtrl.selection = TextSelection.fromPosition(
            TextPosition(offset: _promptCtrl.text.length),
          );
        });
      },
    );
  }

  Future<void> _showCreateProjectDialog() async {
    final nameCtrl = TextEditingController();
    final promptCtrl = TextEditingController();
    bool initGit = true;

    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('สร้างโปรเจ็กใหม่'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'ชื่อโปรเจ็ก (Project Name)',
                    hintText: 'เช่น MyNewApp',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: promptCtrl,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'คำสั่งเริ่มต้นให้ Antigravity (ไม่บังคับ)',
                    hintText: 'เช่น สร้างเว็บ Next.js หน้าแรกให้หน่อย',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('git init อัตโนมัติ'),
                  value: initGit,
                  onChanged: (v) => setDialogState(() => initGit = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('ยกเลิก'),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.create_new_folder),
              label: const Text('สร้าง'),
              onPressed: () async {
                final name = nameCtrl.text.trim();
                if (name.isEmpty) return;
                try {
                  await BridgeApi(widget.config).createProject(
                    name: name,
                    initGit: initGit,
                    initialPrompt: promptCtrl.text.trim(),
                  );
                  if (!ctx.mounted) return;
                  Navigator.of(ctx).pop(true);
                } catch (e) {
                  if (!ctx.mounted) return;
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    SnackBar(content: Text('สร้างไม่สำเร็จ: $e')),
                  );
                }
              },
            ),
          ],
        ),
      ),
    );

    if (created == true && mounted) {
      setState(() => _selectedProject = nameCtrl.text.trim());
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('สร้างโปรเจ็ก "${nameCtrl.text.trim()}" เรียบร้อย!')),
      );
      await _refresh();
    }
    nameCtrl.dispose();
    promptCtrl.dispose();
  }

  Future<void> _sendPrompt() async {
    final prompt = _promptCtrl.text.trim();
    if (prompt.isEmpty) return;
    if (_listening) {
      await _speech.stop();
      setState(() => _listening = false);
    }
    setState(() => _sending = true);
    try {
      await BridgeApi(widget.config).createConversation(
        prompt: prompt,
        projectName: _selectedProject,
      );
      _promptCtrl.clear();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _selectedProject != null
                ? 'ส่งคำสั่งไปที่โปรเจ็ก $_selectedProject แล้ว!'
                : 'ส่งคำสั่งไปที่ Antigravity แล้ว!',
          ),
        ),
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
        // Top action bar: Projects title + Search button + New Project button
        Material(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Column(
              children: [
                Row(
                  children: [
                    const Icon(Icons.folder_special_outlined, size: 18),
                    const SizedBox(width: 6),
                    Text(
                      'Projects (${_projects.length})',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'ค้นหาโปรเจ็ก / แชท',
                      icon: Icon(_showSearch ? Icons.search_off : Icons.search),
                      onPressed: () {
                        setState(() {
                          _showSearch = !_showSearch;
                          if (!_showSearch && _searchCtrl.text.isNotEmpty) {
                            _searchCtrl.clear();
                            _refresh();
                          }
                        });
                      },
                    ),
                    FilledButton.tonalIcon(
                      onPressed: _showCreateProjectDialog,
                      icon: const Icon(Icons.create_new_folder, size: 18),
                      label: const Text('สร้างโปรเจ็ก'),
                    ),
                  ],
                ),
                if (_showSearch)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 4),
                    child: TextField(
                      controller: _searchCtrl,
                      autofocus: true,
                      decoration: InputDecoration(
                        hintText: 'ค้นหาชื่อโปรเจ็กหรือแชท...',
                        prefixIcon: const Icon(Icons.search, size: 20),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            _refresh();
                          },
                        ),
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                      onSubmitted: (_) => _refresh(),
                      onChanged: (_) => _refresh(),
                    ),
                  ),
              ],
            ),
          ),
        ),

        // Horizontal project chips
        if (_projects.isNotEmpty)
          SizedBox(
            height: 48,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              itemCount: _projects.length + 1,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, idx) {
                if (idx == 0) {
                  return ChoiceChip(
                    label: const Text('ทั้งหมด'),
                    selected: _selectedProject == null,
                    onSelected: (_) => setState(() => _selectedProject = null),
                  );
                }
                final proj = _projects[idx - 1];
                final name = proj['name']?.toString() ?? '';
                final hasGit = proj['has_git'] == true;
                return ChoiceChip(
                  avatar: Icon(
                    hasGit ? Icons.folder_copy : Icons.folder_outlined,
                    size: 16,
                  ),
                  label: Text(name),
                  selected: _selectedProject == name,
                  onSelected: (_) {
                    setState(() {
                      _selectedProject = _selectedProject == name ? null : name;
                    });
                  },
                );
              },
            ),
          ),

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
                  Text(_hint ?? 'Launch server inside Antigravity terminal or set .env.'),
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
                          SizedBox(height: 60),
                          Center(child: Text('ไม่พบรายการแชท (ลากลงเพื่อรีเฟรช)')),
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
                          final projectLabel = conv['project_label']?.toString() ?? 'General';

                          return Card(
                            child: ListTile(
                              leading: Icon(
                                isRunning ? Icons.autorenew : Icons.chat_bubble_outline,
                                color: isRunning ? Colors.greenAccent : Colors.tealAccent,
                              ),
                              title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
                              subtitle: Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Wrap(
                                  spacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Theme.of(context).colorScheme.primaryContainer,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        projectLabel,
                                        style: Theme.of(context).textTheme.labelSmall,
                                      ),
                                    ),
                                    Text(
                                      runState.replaceFirst('RUN_STATE_', ''),
                                      style: Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ),

        // Bottom Prompt Composer with Voice Mic button
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_selectedProject != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      'เป้าหมายโปรเจ็ก: $_selectedProject',
                      style: Theme.of(context)
                          .textTheme
                          .labelSmall
                          ?.copyWith(color: Colors.tealAccent),
                    ),
                  ),
                Row(
                  children: [
                    IconButton.filledTonal(
                      tooltip: _listening ? 'หยุดฟัง' : 'พูดแทนการพิมพ์ (ไทย/Eng)',
                      onPressed: _toggleVoiceInput,
                      style: _listening
                          ? IconButton.styleFrom(backgroundColor: Colors.redAccent)
                          : null,
                      icon: Icon(_listening ? Icons.stop : Icons.mic),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _promptCtrl,
                        minLines: 1,
                        maxLines: 3,
                        decoration: InputDecoration(
                          hintText: _listening
                              ? 'กำลังฟังเสียงพูด...'
                              : 'พิมพ์หรือกดไมค์เพื่อสั่งงาน...',
                          border: const OutlineInputBorder(),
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
              ],
            ),
          ),
        ),
      ],
    );
  }
}
