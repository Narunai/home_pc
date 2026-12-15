import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/connection_config.dart';

class PhoneShareTab extends StatefulWidget {
  final ConnectionConfig config;

  const PhoneShareTab({super.key, required this.config});

  @override
  State<PhoneShareTab> createState() => _PhoneShareTabState();
}

class _PhoneShareTabState extends State<PhoneShareTab> {
  static const _channel = MethodChannel('com.narunai.home_pc_mobile/screen_share');

  bool _sharing = false;
  bool _busy = false;
  String? _error;

  int _fps = 20;
  int _quality = 45;
  int _maxWidth = 480;
  Timer? _statusTimer;

  @override
  void initState() {
    super.initState();
    _pollStatus();
    _statusTimer = Timer.periodic(const Duration(seconds: 2), (_) => _pollStatus());
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    super.dispose();
  }

  Future<void> _pollStatus() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('getStatus');
      if (!mounted || res == null) return;
      setState(() {
        _sharing = res['sharing'] == true;
        _error = res['error'] as String?;
      });
    } catch (_) {
      // Non-Android / test environment
    }
  }

  Future<void> _toggleShare() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_sharing) {
        await _channel.invokeMethod('stopShare');
        if (mounted) setState(() => _sharing = false);
      } else {
        final wsUrl = widget.config.phoneMirrorPushWsUri().toString();
        final started = await _channel.invokeMethod<bool>('startShare', {
          'wsUrl': wsUrl,
          'quality': _quality,
          'fps': _fps,
          'maxWidth': _maxWidth,
        });
        if (mounted) {
          setState(() {
            _sharing = started == true;
            if (started != true) {
              _error = 'ยกเลิกการอนุญาตแชร์หน้าจอ';
            }
          });
        }
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Icon(
                  _sharing ? Icons.screen_share : Icons.stop_screen_share_outlined,
                  size: 64,
                  color: _sharing ? Colors.greenAccent : Colors.tealAccent,
                ),
                const SizedBox(height: 12),
                Text(
                  _sharing ? 'กำลังแชร์หน้าจอมือถือขึ้นคอม' : 'แชร์หน้าจอมือถือ → คอม (AWS Direct)',
                  style: Theme.of(context).textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                Text(
                  _sharing
                      ? 'พับแอปนี้ไปเปิดเกมหรือแอปอื่นได้เลย ภาพจะแสดงบนแอป Home PC Studio บนคอมแบบเรียลไทม์'
                      : 'ปลายทาง: ${widget.config.host}:${widget.config.port}',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white70),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      backgroundColor: _sharing ? Colors.redAccent : null,
                    ),
                    onPressed: _busy ? null : _toggleShare,
                    icon: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(_sharing ? Icons.stop : Icons.cast),
                    label: Text(_sharing ? 'หยุดแชร์หน้าจอ' : 'เริ่มแชร์จอมือถือขึ้นคอม'),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('ตั้งค่าคุณภาพการแชร์จอ', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 10),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 360, label: Text('360p เร็วมาก')),
                    ButtonSegment(value: 480, label: Text('480p สมดุล')),
                    ButtonSegment(value: 720, label: Text('720p ชัด')),
                  ],
                  selected: {_maxWidth},
                  onSelectionChanged: _sharing
                      ? null
                      : (v) => setState(() => _maxWidth = v.first),
                ),
                const SizedBox(height: 14),
                Text('FPS: $_fps'),
                Slider(
                  value: _fps.toDouble(),
                  min: 10,
                  max: 30,
                  divisions: 4,
                  onChanged: _sharing ? null : (v) => setState(() => _fps = v.round()),
                ),
                Text('WebP Quality: $_quality% (ยิ่งต่ำยิ่งไว)'),
                Slider(
                  value: _quality.toDouble(),
                  min: 25,
                  max: 80,
                  divisions: 11,
                  onChanged: _sharing ? null : (v) => setState(() => _quality = v.round()),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Card(
          child: ListTile(
            leading: Icon(Icons.desktop_windows, color: Colors.tealAccent),
            title: Text('วิธีดูหน้าจอบนคอม (Home PC Studio)'),
            subtitle: Text(
              'ดับเบิลคลิกไฟล์ HomePC_App.bat บนคอม จะเปิดหน้าต่างแอป PC ที่แสดงหน้าจอมือถือสดๆ พร้อมจัดการแอปและสถานะคอมในที่เดียว',
            ),
          ),
        ),
      ],
    );
  }
}
