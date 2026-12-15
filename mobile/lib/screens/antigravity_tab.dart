import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../models/connection_config.dart';
import '../services/bridge_api.dart';
import 'conversation_detail_screen.dart';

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
  bool _groupByProject = true;

  String? _hint;
  String? _error;
  String? _selectedProject;
  String? _selectedProjectId;
  String _statusFilter = ''; // '', 'running', 'pinned', 'starred'
  String _selectedModel = 'flash';

  List<Map<String, dynamic>> _localProjects = [];
  List<Map<String, dynamic>> _projectSummaries = [];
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
      final localProjs = results[1] as List<Map<String, dynamic>>;
      final configured = st['configured'] == true;

      List<Map<String, dynamic>> convs = [];
      List<Map<String, dynamic>> summaries = [];
      if (configured) {
        final convResp = await api.listConversationsFull(
          query: q,
          project: _selectedProject ?? '',
          status: _statusFilter,
          pageSize: 60,
        );
        convs = (convResp['conversations'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
        summaries = (convResp['projects_summary'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
      }
      if (!mounted) return;
      setState(() {
        _configured = configured;
        _hint = st['hint'] as String?;
        _localProjects = localProjs;
        _projectSummaries = summaries;
        _conversations = convs;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> _mergedProjectChips() {
    final byName = <String, Map<String, dynamic>>{};
    for (final s in _projectSummaries) {
      final name = s['name']?.toString() ?? 'General';
      byName[name.toLowerCase()] = {
        'name': name,
        'project_id': s['project_id']?.toString() ?? '',
        'count': s['count'] ?? 0,
        'running_count': s['running_count'] ?? 0,
      };
    }
    for (final lp in _localProjects) {
      final name = lp['name']?.toString() ?? '';
      if (name.isEmpty) continue;
      final key = name.toLowerCase();
      byName.putIfAbsent(
        key,
        () => {
          'name': name,
          'project_id': '',
          'count': 0,
          'running_count': 0,
        },
      );
    }
    final list = byName.values.toList();
    list.sort((a, b) {
      final rCmp = (b['running_count'] as int).compareTo(a['running_count'] as int);
      if (rCmp != 0) return rCmp;
      final cCmp = (b['count'] as int).compareTo(a['count'] as int);
      if (cCmp != 0) return cCmp;
      return (a['name'] as String).toLowerCase().compareTo((b['name'] as String).toLowerCase());
    });
    return list;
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
      setState(() {
        _selectedProject = nameCtrl.text.trim();
        _selectedProjectId = null;
      });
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
      final resp = await BridgeApi(widget.config).createConversation(
        prompt: prompt,
        projectName: _selectedProject,
        projectId: _selectedProjectId,
        model: _selectedModel,
      );
      _promptCtrl.clear();
      if (!mounted) return;
      final newConv = resp['conversation'] as Map<String, dynamic>?;
      final newId = newConv?['id']?.toString();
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
      if (newId != null && newId.isNotEmpty && mounted) {
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ConversationDetailScreen(
              config: widget.config,
              conversationId: newId,
              initialTitle: prompt.length > 40 ? '${prompt.substring(0, 40)}...' : prompt,
              projectLabel: _selectedProject ?? 'General',
              projectId: _selectedProjectId,
            ),
          ),
        );
        if (mounted) _refresh();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _openConversation(Map<String, dynamic> conv) async {
    final id = conv['id']?.toString() ?? '';
    if (id.isEmpty) return;
    final ann = conv['annotations'] as Map<String, dynamic>? ?? {};
    final state = conv['state'] as Map<String, dynamic>? ?? {};
    final title = (ann['title'] as String?)?.isNotEmpty == true
        ? ann['title'] as String
        : (state['summary'] as String? ?? id);
    final projLabel = conv['project_label']?.toString() ?? 'General';
    final projId = conv['project_id']?.toString();

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ConversationDetailScreen(
          config: widget.config,
          conversationId: id,
          initialTitle: title,
          projectLabel: projLabel,
          projectId: projId,
        ),
      ),
    );
    if (mounted) _refresh();
  }

  Widget _buildConversationTile(Map<String, dynamic> conv, {bool showProjectBadge = true}) {
    final annotations = conv['annotations'] as Map<String, dynamic>? ?? {};
    final state = conv['state'] as Map<String, dynamic>? ?? {};
    final title = (annotations['title'] as String?)?.isNotEmpty == true
        ? annotations['title'] as String
        : (state['summary'] as String? ?? conv['id']?.toString() ?? 'Untitled');
    final summary = state['summary']?.toString() ?? '';
    final runState = state['runState'] as String? ?? 'RUN_STATE_IDLE';
    final isRunning = runState.contains('RUNNING');
    final isPinned = annotations['pinned'] == true;
    final isStarred = annotations['starred'] == true;
    final projectLabel = conv['project_label']?.toString() ?? 'General';

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: () => _openConversation(conv),
        leading: Icon(
          isRunning ? Icons.autorenew : Icons.chat_bubble_outline,
          color: isRunning ? Colors.greenAccent : Colors.tealAccent,
        ),
        title: Row(
          children: [
            if (isPinned)
              const Padding(
                padding: EdgeInsets.only(right: 4),
                child: Icon(Icons.push_pin, size: 14, color: Colors.amber),
              ),
            if (isStarred)
              const Padding(
                padding: EdgeInsets.only(right: 4),
                child: Icon(Icons.star, size: 14, color: Colors.amberAccent),
              ),
            Expanded(
              child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (summary.isNotEmpty && summary != title)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  summary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white60),
                ),
              ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (showProjectBadge)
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
                  isRunning ? '● กำลังรัน' : 'IDLE',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: isRunning ? Colors.greenAccent : Colors.white54,
                      ),
                ),
              ],
            ),
          ],
        ),
        trailing: const Icon(Icons.chevron_right, size: 20, color: Colors.white38),
      ),
    );
  }

  Widget _buildConversationList() {
    if (_loading && _conversations.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_conversations.isEmpty) {
      return ListView(
        children: [
          const SizedBox(height: 60),
          Center(
            child: Text(
              _selectedProject != null
                  ? 'ไม่พบแชทในโปรเจ็ก "$_selectedProject"'
                  : 'ไม่พบรายการแชท (ลากลงเพื่อรีเฟรช)',
            ),
          ),
        ],
      );
    }

    if (!_groupByProject || _selectedProject != null) {
      return ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        itemCount: _conversations.length,
        itemBuilder: (context, idx) => _buildConversationTile(
          _conversations[idx],
          showProjectBadge: _selectedProject == null,
        ),
      );
    }

    // Group conversations by project_label
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final c in _conversations) {
      final label = c['project_label']?.toString() ?? 'General';
      grouped.putIfAbsent(label, () => []).add(c);
    }
    final groupKeys = grouped.keys.toList();

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      itemCount: groupKeys.length,
      itemBuilder: (context, idx) {
        final projName = groupKeys[idx];
        final items = grouped[projName]!;
        final runningCount = items
            .where((c) => ((c['state'] as Map?)?['runState']?.toString() ?? '').contains('RUNNING'))
            .length;
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          clipBehavior: Clip.antiAlias,
          child: ExpansionTile(
            initiallyExpanded: idx < 3 || runningCount > 0,
            leading: const Icon(Icons.folder_special, color: Colors.tealAccent),
            title: Text(projName, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
              runningCount > 0
                  ? '${items.length} แชท • กำลังรัน $runningCount'
                  : '${items.length} แชท',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            children: items
                .map((c) => _buildConversationTile(c, showProjectBadge: false))
                .toList(),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final chips = _mergedProjectChips();

    return Column(
      children: [
        // Top bar: View mode toggle, Search, Create Project
        Material(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Column(
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: _groupByProject ? 'สลับเป็นเรียงตามเวลา' : 'จัดกลุ่มตามโปรเจ็ก',
                      icon: Icon(_groupByProject ? Icons.workspaces : Icons.view_list),
                      onPressed: () => setState(() => _groupByProject = !_groupByProject),
                    ),
                    Text(
                      _groupByProject ? 'จัดกลุ่มโปรเจ็ก' : 'เรียงตามเวลา',
                      style: Theme.of(context).textTheme.labelLarge,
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
                        hintText: 'ค้นหาชื่อโปรเจ็กหรือประวัติแชท...',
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

        // Project filter chips (tapping filters conversations immediately!)
        SizedBox(
          height: 46,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            itemCount: chips.length + 1,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, idx) {
              if (idx == 0) {
                return ChoiceChip(
                  label: const Text('ทั้งหมด'),
                  selected: _selectedProject == null,
                  onSelected: (_) {
                    setState(() {
                      _selectedProject = null;
                      _selectedProjectId = null;
                    });
                    _refresh();
                  },
                );
              }
              final p = chips[idx - 1];
              final name = p['name'] as String;
              final pid = p['project_id'] as String;
              final count = p['count'] as int;
              final label = count > 0 ? '$name ($count)' : name;
              return ChoiceChip(
                label: Text(label),
                selected: _selectedProject == name,
                onSelected: (_) {
                  setState(() {
                    if (_selectedProject == name) {
                      _selectedProject = null;
                      _selectedProjectId = null;
                    } else {
                      _selectedProject = name;
                      _selectedProjectId = pid.isNotEmpty ? pid : null;
                    }
                  });
                  _refresh();
                },
              );
            },
          ),
        ),

        // Status filter strip (All / Running / Pinned / Starred)
        SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final entry in const [
                ('', 'ทุกสถานะ'),
                ('running', 'กำลังรัน'),
                ('pinned', 'ปักหมุด'),
                ('starred', 'ติดดาว'),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(entry.$2, style: const TextStyle(fontSize: 12)),
                    selected: _statusFilter == entry.$1,
                    onSelected: (_) {
                      setState(() => _statusFilter = entry.$1);
                      _refresh();
                    },
                  ),
                ),
            ],
          ),
        ),

        if (_error != null)
          MaterialBanner(
            content: Text(_error!),
            actions: [
              TextButton(onPressed: _refresh, child: const Text('ลองใหม่')),
            ],
          ),
        if (!_configured && _error == null && !_loading)
          Card(
            margin: const EdgeInsets.all(12),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(_hint ?? 'Antigravity Bridge Not Linked Yet.'),
            ),
          ),

        Expanded(
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: _buildConversationList(),
          ),
        ),

        // Bottom Prompt Composer with Voice Mic + Model selector
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      _selectedProject != null
                          ? 'โปรเจ็ก: $_selectedProject'
                          : 'โปรเจ็ก: General',
                      style: Theme.of(context)
                          .textTheme
                          .labelSmall
                          ?.copyWith(color: Colors.tealAccent),
                    ),
                    const Spacer(),
                    DropdownButton<String>(
                      value: _selectedModel,
                      isDense: true,
                      underline: const SizedBox.shrink(),
                      style: Theme.of(context).textTheme.labelSmall,
                      items: const [
                        DropdownMenuItem(value: 'flash', child: Text('Model: Flash')),
                        DropdownMenuItem(value: 'pro', child: Text('Model: Pro')),
                        DropdownMenuItem(value: 'flash_lite', child: Text('Model: Lite')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _selectedModel = v);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 4),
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
                              : 'พิมพ์หรือกดไมค์เพื่อเริ่มแชทใหม่...',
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
