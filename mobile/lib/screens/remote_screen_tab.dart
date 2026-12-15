import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/connection_config.dart';

class RemoteScreenTab extends StatefulWidget {
  final ConnectionConfig config;

  const RemoteScreenTab({super.key, required this.config});

  @override
  State<RemoteScreenTab> createState() => _RemoteScreenTabState();
}

class _RemoteScreenTabState extends State<RemoteScreenTab> {
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Uint8List? _latestFrame;

  bool _connected = false;
  String _statusText = 'Disconnected';
  double _aspectRatio = 16 / 9;

  int _fps = 20;
  int _quality = 60;
  double _scale = 0.75;
  bool _fullscreen = false;
  int? _activePointerId;

  @override
  void dispose() {
    _disconnect(notify: false);
    super.dispose();
  }

  void _connect() {
    _disconnect();
    setState(() {
      _statusText = 'Connecting to ${widget.config.host}...';
    });

    try {
      final uri = widget.config.streamWsUri(
        fps: _fps,
        quality: _quality,
        scale: _scale,
      );
      final channel = WebSocketChannel.connect(uri);
      _channel = channel;
      _sub = channel.stream.listen(
        (event) {
          if (event is Uint8List) {
            if (!mounted) return;
            setState(() {
              _latestFrame = event;
              _connected = true;
              _statusText = 'Connected';
            });
          } else if (event is List<int>) {
            if (!mounted) return;
            setState(() {
              _latestFrame = Uint8List.fromList(event);
              _connected = true;
              _statusText = 'Connected';
            });
          } else if (event is String) {
            final msg = jsonDecode(event) as Map<String, dynamic>;
            if (msg['type'] == 'meta') {
              final w = (msg['width'] as num?)?.toDouble() ?? 1920;
              final h = (msg['height'] as num?)?.toDouble() ?? 1080;
              if (w > 0 && h > 0 && mounted) {
                setState(() {
                  _aspectRatio = w / h;
                  _connected = true;
                  _statusText = 'Connected (${w.toInt()}x${h.toInt()})';
                });
              }
            }
          }
        },
        onError: (Object err) {
          if (!mounted) return;
          setState(() {
            _connected = false;
            _statusText = 'Error: $err';
          });
        },
        onDone: () {
          if (!mounted) return;
          setState(() {
            _connected = false;
            _statusText = 'Disconnected';
          });
        },
      );
    } catch (e) {
      setState(() {
        _connected = false;
        _statusText = 'Connect failed: $e';
      });
    }
  }

  void _disconnect({bool notify = true}) {
    _sub?.cancel();
    _sub = null;
    _channel?.sink.close();
    _channel = null;
    _activePointerId = null;
    if (notify && mounted) {
      setState(() {
        _connected = false;
        _statusText = 'Disconnected';
      });
    }
  }

  void _sendInput(Map<String, dynamic> payload) {
    if (_channel == null || !_connected) return;
    _channel!.sink.add(jsonEncode(payload));
  }

  void _handlePointer(String type, Offset localPosition, Size boxSize) {
    if (boxSize.width <= 0 || boxSize.height <= 0) return;
    final nx = (localPosition.dx / boxSize.width).clamp(0.0, 1.0);
    final ny = (localPosition.dy / boxSize.height).clamp(0.0, 1.0);
    _sendInput({'type': type, 'x': nx, 'y': ny});
  }

  Future<void> _showKeyboardDialog() async {
    final controller = TextEditingController();
    final speech = stt.SpeechToText();
    bool listening = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Send Text / Voice / Keys'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: controller,
                      autofocus: true,
                      decoration: InputDecoration(
                        hintText: listening ? 'กำลังฟัง...' : 'พิมพ์หรือกดไมค์...',
                        border: const OutlineInputBorder(),
                      ),
                      onSubmitted: (val) {
                        if (val.isNotEmpty) {
                          _sendInput({'type': 'text', 'text': val});
                          _sendInput({'type': 'key', 'key': 'enter'});
                        }
                        Navigator.of(ctx).pop();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: 'พูดแทนการพิมพ์',
                    style: listening
                        ? IconButton.styleFrom(backgroundColor: Colors.redAccent)
                        : null,
                    icon: Icon(listening ? Icons.stop : Icons.mic),
                    onPressed: () async {
                      if (listening) {
                        await speech.stop();
                        setDialogState(() => listening = false);
                        return;
                      }
                      final ok = await speech.initialize();
                      if (!ok) return;
                      setDialogState(() => listening = true);
                      await speech.listen(
                        listenOptions: stt.SpeechListenOptions(localeId: 'th_TH'),
                        onResult: (res) {
                          setDialogState(() => controller.text = res.recognizedWords);
                        },
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  ActionChip(
                    label: const Text('ESC / Back'),
                    onPressed: () => _sendInput({'type': 'key', 'key': 'escape'}),
                  ),
                  ActionChip(
                    label: const Text('Backspace'),
                    onPressed: () => _sendInput({'type': 'key', 'key': 'backspace'}),
                  ),
                  ActionChip(
                    label: const Text('Enter'),
                    onPressed: () => _sendInput({'type': 'key', 'key': 'enter'}),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close')),
            FilledButton(
              onPressed: () {
                if (controller.text.isNotEmpty) {
                  _sendInput({'type': 'text', 'text': controller.text});
                }
                Navigator.of(ctx).pop();
              },
              child: const Text('Send'),
            ),
          ],
        ),
      ),
    );
    await speech.stop();
    controller.dispose();
  }

  void _showQualitySheet() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Stream Quality', style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 12),
              Text('FPS: $_fps'),
              Slider(
                value: _fps.toDouble(),
                min: 5,
                max: 30,
                divisions: 5,
                onChanged: (v) {
                  setModalState(() => _fps = v.round());
                  setState(() => _fps = v.round());
                  _sendInput({'type': 'config', 'fps': _fps, 'quality': _quality, 'scale': _scale});
                },
              ),
              Text('JPEG Quality: $_quality%'),
              Slider(
                value: _quality.toDouble(),
                min: 30,
                max: 90,
                divisions: 6,
                onChanged: (v) {
                  setModalState(() => _quality = v.round());
                  setState(() => _quality = v.round());
                  _sendInput({'type': 'config', 'fps': _fps, 'quality': _quality, 'scale': _scale});
                },
              ),
              Text('Resolution Scale: ${(_scale * 100).round()}%'),
              Slider(
                value: _scale,
                min: 0.4,
                max: 1.0,
                divisions: 6,
                onChanged: (v) {
                  setModalState(() => _scale = v);
                  setState(() => _scale = v);
                  _sendInput({'type': 'config', 'fps': _fps, 'quality': _quality, 'scale': _scale});
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Column(
          children: [
            if (!_fullscreen)
              Material(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(
                    children: [
                      Icon(
                        _connected ? Icons.circle : Icons.circle_outlined,
                        size: 12,
                        color: _connected ? Colors.greenAccent : Colors.grey,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _statusText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Back (ESC)',
                        icon: const Icon(Icons.arrow_back, size: 20),
                        onPressed: _connected
                            ? () => _sendInput({'type': 'key', 'key': 'escape'})
                            : null,
                      ),
                      IconButton(
                        tooltip: 'Keyboard / Voice',
                        icon: const Icon(Icons.keyboard, size: 20),
                        onPressed: _connected ? _showKeyboardDialog : null,
                      ),
                      IconButton(
                        tooltip: 'Quality & FPS',
                        icon: const Icon(Icons.tune, size: 20),
                        onPressed: _showQualitySheet,
                      ),
                      IconButton(
                        tooltip: 'Fullscreen',
                        icon: const Icon(Icons.fullscreen, size: 20),
                        onPressed: _connected ? () => setState(() => _fullscreen = true) : null,
                      ),
                      FilledButton.tonalIcon(
                        onPressed: _connected ? _disconnect : _connect,
                        icon: Icon(_connected ? Icons.stop : Icons.play_arrow, size: 18),
                        label: Text(_connected ? 'Stop' : 'Connect'),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: Container(
                color: Colors.black,
                alignment: Alignment.center,
                child: _latestFrame == null
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.touch_app, size: 56, color: Colors.white38),
                          const SizedBox(height: 12),
                          const Text(
                            'Tap & Drag Remote Screen (Emulator Ready)',
                            style: TextStyle(color: Colors.white70),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'ZeroTier Host: ${widget.config.host}:${widget.config.port}',
                            style: const TextStyle(color: Colors.white38, fontSize: 12),
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: _connect,
                            icon: const Icon(Icons.cast_connected),
                            label: const Text('Start Remote Screen'),
                          ),
                        ],
                      )
                    : AspectRatio(
                        aspectRatio: _aspectRatio,
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final size = Size(constraints.maxWidth, constraints.maxHeight);
                            return Listener(
                              behavior: HitTestBehavior.opaque,
                              onPointerDown: (event) {
                                if (_activePointerId != null) return;
                                _activePointerId = event.pointer;
                                _handlePointer('down', event.localPosition, size);
                              },
                              onPointerMove: (event) {
                                if (_activePointerId != event.pointer) return;
                                _handlePointer('move', event.localPosition, size);
                              },
                              onPointerUp: (event) {
                                if (_activePointerId != event.pointer) return;
                                _handlePointer('up', event.localPosition, size);
                                _activePointerId = null;
                              },
                              onPointerCancel: (event) {
                                if (_activePointerId != event.pointer) return;
                                _handlePointer('up', event.localPosition, size);
                                _activePointerId = null;
                              },
                              child: Image.memory(
                                _latestFrame!,
                                fit: BoxFit.fill,
                                gaplessPlayback: true,
                                filterQuality: FilterQuality.low,
                              ),
                            );
                          },
                        ),
                      ),
              ),
            ),
          ],
        ),
        if (_fullscreen)
          Positioned(
            top: 8,
            right: 8,
            child: Opacity(
              opacity: 0.7,
              child: Row(
                children: [
                  IconButton.filledTonal(
                    tooltip: 'Back (ESC)',
                    icon: const Icon(Icons.arrow_back, size: 18),
                    onPressed: () => _sendInput({'type': 'key', 'key': 'escape'}),
                  ),
                  const SizedBox(width: 4),
                  IconButton.filledTonal(
                    tooltip: 'Exit Fullscreen',
                    icon: const Icon(Icons.fullscreen_exit, size: 18),
                    onPressed: () => setState(() => _fullscreen = false),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
