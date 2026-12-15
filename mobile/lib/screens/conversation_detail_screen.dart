import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../models/connection_config.dart';
import '../services/bridge_api.dart';

class ConversationDetailScreen extends StatefulWidget {
  final ConnectionConfig config;
  final String conversationId;
  final String initialTitle;
  final String projectLabel;
  final String? projectId;

  const ConversationDetailScreen({
    super.key,
    required this.config,
    required this.conversationId,
    required this.initialTitle,
    required this.projectLabel,
    this.projectId,
  });

  @override
  State<ConversationDetailScreen> createState() => _ConversationDetailScreenState();
}

class _ConversationDetailScreenState extends State<ConversationDetailScreen> {
  final _scrollCtrl = ScrollController();
  final _promptCtrl = TextEditingController();
  final stt.SpeechToText _speech = stt.SpeechToText();

  Timer? _pollTimer;
  bool _loading = true;
  bool _sending = false;
  bool _autoRefresh = true;
  bool _showTools = false;
  bool _listening = false;

  String? _error;
  String _title = '';
  String _runState = 'RUN_STATE_IDLE';
  bool _pinned = false;
  bool _starred = false;
  List<Map<String, dynamic>> _messages = [];

  @override
  void initState() {
    super.initState();
    _title = widget.initialTitle;
    _loadMessages(scrollToEnd: true);
    _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (_autoRefresh && _runState.contains('RUNNING')) {
        _loadMessages(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _speech.stop();
    _scrollCtrl.dispose();
    _promptCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadMessages({bool silent = false, bool scrollToEnd = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final data = await BridgeApi(widget.config).getConversationMessages(widget.conversationId);
      final conv = data['conversation'] as Map<String, dynamic>? ?? {};
      final ann = conv['annotations'] as Map<String, dynamic>? ?? {};
      final state = conv['state'] as Map<String, dynamic>? ?? {};
      final msgs = (data['messages'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();

      if (!mounted) return;
      setState(() {
        final t = ann['title']?.toString();
        if (t != null && t.isNotEmpty) _title = t;
        _runState = state['runState']?.toString() ?? _runState;
        _pinned = ann['pinned'] == true;
        _starred = ann['starred'] == true;
        _messages = msgs;
        _error = null;
      });
      if (scrollToEnd && _messages.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scrollCtrl.hasClients) {
            _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
          }
        });
      }
    } catch (e) {
      if (!mounted) return;
      if (!silent) setState(() => _error = e.toString());
    } finally {
      if (!silent && mounted) setState(() => _loading = false);
    }
  }

  Future<void> _togglePin() async {
    try {
      await BridgeApi(widget.config).updateConversation(widget.conversationId, pinned: !_pinned);
      if (mounted) setState(() => _pinned = !_pinned);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  Future<void> _toggleStar() async {
    try {
      await BridgeApi(widget.config).updateConversation(widget.conversationId, starred: !_starred);
      if (mounted) setState(() => _starred = !_starred);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  Future<void> _renameDialog() async {
    final ctrl = TextEditingController(text: _title);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('เปลี่ยนชื่อแชท'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('ยกเลิก')),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('บันทึก'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (saved == null || saved.isEmpty) return;
    try {
      await BridgeApi(widget.config).updateConversation(widget.conversationId, title: saved);
      if (mounted) setState(() => _title = saved);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Rename failed: $e')));
    }
  }

  Future<void> _toggleVoice() async {
    if (_listening) {
      await _speech.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    final ok = await _speech.initialize(
      onStatus: (s) {
        if ((s == 'done' || s == 'notListening') && mounted) {
          setState(() => _listening = false);
        }
      },
    );
    if (!ok || !mounted) return;
    setState(() => _listening = true);
    await _speech.listen(
      listenOptions: stt.SpeechListenOptions(localeId: 'th_TH'),
      onResult: (res) {
        if (!mounted) return;
        setState(() => _promptCtrl.text = res.recognizedWords);
      },
    );
  }

  Future<void> _sendFollowUp() async {
    final text = _promptCtrl.text.trim();
    if (text.isEmpty) return;
    if (_listening) {
      await _speech.stop();
      setState(() => _listening = false);
    }
    setState(() => _sending = true);
    try {
      final result = await BridgeApi(widget.config).createConversation(
        prompt: '[Follow-up to "$_title"]\n$text',
        title: '$_title (ต่อ)',
        projectName: widget.projectLabel,
        projectId: widget.projectId,
      );
      _promptCtrl.clear();
      if (!mounted) return;
      final newConv = result['conversation'] as Map<String, dynamic>?;
      final newId = newConv?['id']?.toString();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ส่งคำสั่งต่อเนื่องให้ Antigravity แล้ว!')),
      );
      if (newId != null && newId.isNotEmpty) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => ConversationDetailScreen(
              config: widget.config,
              conversationId: newId,
              initialTitle: '$_title (ต่อ)',
              projectLabel: widget.projectLabel,
              projectId: widget.projectId,
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed: $e')));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isRunning = _runState.contains('RUNNING');
    final visibleMessages = _showTools
        ? _messages
        : _messages.where((m) => m['role'] != 'tool').toList();

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15)),
            Row(
              children: [
                Text(
                  widget.projectLabel,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Colors.tealAccent),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.circle,
                  size: 8,
                  color: isRunning ? Colors.greenAccent : Colors.grey,
                ),
                const SizedBox(width: 4),
                Text(
                  isRunning ? 'RUNNING' : 'IDLE',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: _showTools ? 'ซ่อนขั้นตอน Tool' : 'แสดงขั้นตอน Tool',
            icon: Icon(_showTools ? Icons.build_circle : Icons.build_circle_outlined),
            onPressed: () => setState(() => _showTools = !_showTools),
          ),
          IconButton(
            tooltip: _pinned ? 'เลิกปักหมุด' : 'ปักหมุด',
            icon: Icon(_pinned ? Icons.push_pin : Icons.push_pin_outlined),
            onPressed: _togglePin,
          ),
          PopupMenuButton<String>(
            onSelected: (val) {
              if (val == 'star') _toggleStar();
              if (val == 'rename') _renameDialog();
              if (val == 'live') setState(() => _autoRefresh = !_autoRefresh);
              if (val == 'refresh') _loadMessages();
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'refresh', child: const Text('รีเฟรชประวัติ')),
              PopupMenuItem(
                value: 'live',
                child: Text(_autoRefresh ? 'ปิด Auto-Refresh' : 'เปิด Auto-Refresh'),
              ),
              PopupMenuItem(
                value: 'star',
                child: Text(_starred ? 'เอาดาวออก' : 'ติดดาว'),
              ),
              const PopupMenuItem(value: 'rename', child: Text('เปลี่ยนชื่อแชท')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (_error != null)
            MaterialBanner(
              content: Text(_error!),
              actions: [
                TextButton(onPressed: () => _loadMessages(), child: const Text('ลองใหม่')),
              ],
            ),
          Expanded(
            child: _loading && _messages.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : visibleMessages.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.history_toggle_off, size: 48, color: Colors.white38),
                            const SizedBox(height: 8),
                            const Text('ยังไม่มีประวัติข้อความในแชทนี้'),
                            const SizedBox(height: 12),
                            FilledButton.tonalIcon(
                              onPressed: () => _loadMessages(),
                              icon: const Icon(Icons.refresh),
                              label: const Text('โหลดใหม่'),
                            ),
                          ],
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: () => _loadMessages(),
                        child: ListView.builder(
                          controller: _scrollCtrl,
                          padding: const EdgeInsets.all(12),
                          itemCount: visibleMessages.length,
                          itemBuilder: (context, idx) {
                            final msg = visibleMessages[idx];
                            final role = msg['role']?.toString() ?? 'assistant';
                            final text = msg['text']?.toString() ?? '';

                            if (role == 'tool') {
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 3),
                                child: Center(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: Colors.white10,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Text(
                                      text,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(color: Colors.white60),
                                    ),
                                  ),
                                ),
                              );
                            }

                            final isUser = role == 'user';
                            return Align(
                              alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                              child: Container(
                                constraints: BoxConstraints(
                                  maxWidth: MediaQuery.of(context).size.width * 0.86,
                                ),
                                margin: const EdgeInsets.symmetric(vertical: 6),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: isUser
                                      ? const Color(0xFF0F4C5C)
                                      : Theme.of(context).colorScheme.surfaceContainerHigh,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          isUser ? Icons.person : Icons.auto_awesome,
                                          size: 14,
                                          color: isUser ? Colors.tealAccent : Colors.amberAccent,
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          isUser ? 'คุณ' : 'Antigravity',
                                          style: Theme.of(context).textTheme.labelSmall,
                                        ),
                                        const Spacer(),
                                        InkWell(
                                          onTap: () {
                                            Clipboard.setData(ClipboardData(text: text));
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              const SnackBar(
                                                content: Text('คัดลอกข้อความแล้ว'),
                                                duration: Duration(seconds: 1),
                                              ),
                                            );
                                          },
                                          child: const Padding(
                                            padding: EdgeInsets.all(2),
                                            child: Icon(Icons.copy, size: 14, color: Colors.white54),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    SelectableText(
                                      text,
                                      style: const TextStyle(height: 1.4),
                                    ),
                                  ],
                                ),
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
                  IconButton.filledTonal(
                    tooltip: _listening ? 'หยุดฟัง' : 'พูดคำสั่งต่อ',
                    style: _listening
                        ? IconButton.styleFrom(backgroundColor: Colors.redAccent)
                        : null,
                    onPressed: _toggleVoice,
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
                            : 'สั่งงานต่อในโปรเจ็ก ${widget.projectLabel}...',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _sending ? null : _sendFollowUp,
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
      ),
    );
  }
}
