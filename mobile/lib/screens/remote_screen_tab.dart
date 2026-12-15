import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/connection_config.dart';
import '../utils/remote_viewport_math.dart';

class _ActivePointer {
  final Offset downPos;
  Offset lastPos;
  final DateTime downTime;

  _ActivePointer({
    required this.downPos,
    required this.lastPos,
    required this.downTime,
  });
}

class _TouchFeedback {
  final Offset position;
  final bool isRightClick;

  const _TouchFeedback({required this.position, required this.isRightClick});
}

class RemoteScreenTab extends StatefulWidget {
  final ConnectionConfig config;
  final ValueChanged<bool>? onFullscreenChanged;

  const RemoteScreenTab({
    super.key,
    required this.config,
    this.onFullscreenChanged,
  });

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
  int _quality = 92;
  double _scale = 1.0;
  bool _fullscreen = false;
  bool _landscape = false;
  bool _panMode = false;
  bool _rightClickMode = false;

  ViewportTransformState _viewport = const ViewportTransformState();

  // Multi-touch gesture tracking (Tap & Drag + Right-Click Toggle + 2-finger Right-Click + Pinch-Zoom)
  final Map<int, _ActivePointer> _pointers = {};
  int? _primaryPointerId;
  bool _leftButtonDown = false;
  Timer? _pendingDownTimer;
  Offset? _pendingDownPos;
  Size _lastViewportSize = Size.zero;

  bool _twoFingerActive = false;
  bool _twoFingerWasPinchOrPan = false;
  DateTime? _twoFingerStartTime;
  Offset _twoFingerStartMidpoint = Offset.zero;
  double _twoFingerAccumulatedMove = 0.0;
  double _prevPinchDistance = 0.0;
  Offset _prevPinchFocal = Offset.zero;

  _TouchFeedback? _feedback;
  Timer? _feedbackTimer;

  @override
  void dispose() {
    _pendingDownTimer?.cancel();
    _feedbackTimer?.cancel();
    if (_fullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    if (_landscape) {
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    }
    _disconnect(notify: false);
    super.dispose();
  }

  void _setFullscreen(bool enabled) {
    setState(() => _fullscreen = enabled);
    widget.onFullscreenChanged?.call(enabled);
    if (enabled) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  Future<void> _toggleLandscape() async {
    final next = !_landscape;
    setState(() {
      _landscape = next;
      _viewport = const ViewportTransformState();
    });
    if (next) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
    }
  }

  void _zoomBy(double factor) {
    if (_lastViewportSize.isEmpty) return;
    final center = Offset(_lastViewportSize.width / 2, _lastViewportSize.height / 2);
    setState(() {
      _viewport = _viewport.applyPinchPan(
        scaleFactor: factor,
        prevFocal: center,
        currFocal: center,
        viewportSize: _lastViewportSize,
      );
      if (_viewport.scale <= 1.01) {
        _viewport = const ViewportTransformState();
      }
    });
  }

  void _resetZoom() {
    setState(() {
      _viewport = const ViewportTransformState();
      _panMode = false;
    });
  }

  void _showTapFeedback(Offset pos, {required bool isRightClick}) {
    _feedbackTimer?.cancel();
    setState(() => _feedback = _TouchFeedback(position: pos, isRightClick: isRightClick));
    _feedbackTimer = Timer(const Duration(milliseconds: 280), () {
      if (mounted) setState(() => _feedback = null);
    });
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
    _pendingDownTimer?.cancel();
    _pendingDownTimer = null;
    _sub?.cancel();
    _sub = null;
    _channel?.sink.close();
    _channel = null;
    _pointers.clear();
    _primaryPointerId = null;
    _leftButtonDown = false;
    _twoFingerActive = false;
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

  void _sendPointerAtViewportPos(String type, Offset viewportPos, Size viewportSize) {
    final norm = _viewport.viewportToNormalized(
      viewportPoint: viewportPos,
      viewportSize: viewportSize,
      aspectRatio: _aspectRatio,
    );
    if (norm == null) return;
    _sendInput({'type': type, 'x': norm.dx, 'y': norm.dy});
  }

  void _flushPendingDown(Size viewportSize) {
    _pendingDownTimer?.cancel();
    _pendingDownTimer = null;
    if (_pendingDownPos != null &&
        !_leftButtonDown &&
        !_twoFingerActive &&
        !_panMode &&
        !_rightClickMode) {
      _sendPointerAtViewportPos('down', _pendingDownPos!, viewportSize);
      _leftButtonDown = true;
      _pendingDownPos = null;
    }
  }

  void _onPointerDown(PointerDownEvent event, Size viewportSize) {
    _lastViewportSize = viewportSize;
    final now = DateTime.now();
    _pointers[event.pointer] = _ActivePointer(
      downPos: event.localPosition,
      lastPos: event.localPosition,
      downTime: now,
    );

    if (_pointers.length == 1) {
      _primaryPointerId = event.pointer;
      _twoFingerActive = false;
      _twoFingerWasPinchOrPan = false;
      if (!_panMode && !_rightClickMode) {
        _pendingDownPos = event.localPosition;
        _pendingDownTimer?.cancel();
        _pendingDownTimer = Timer(const Duration(milliseconds: 45), () {
          if (mounted) _flushPendingDown(viewportSize);
        });
      }
    } else if (_pointers.length == 2) {
      _pendingDownTimer?.cancel();
      _pendingDownTimer = null;
      _pendingDownPos = null;
      if (_leftButtonDown) {
        final primary = _pointers[_primaryPointerId];
        _sendPointerAtViewportPos('up', primary?.lastPos ?? event.localPosition, viewportSize);
        _leftButtonDown = false;
      }

      final pts = _pointers.values.toList();
      final p0 = pts[0].lastPos;
      final p1 = pts[1].lastPos;
      final mid = (p0 + p1) / 2.0;

      _twoFingerActive = true;
      _twoFingerWasPinchOrPan = false;
      _twoFingerStartTime = now;
      _twoFingerStartMidpoint = mid;
      _twoFingerAccumulatedMove = 0.0;
      _prevPinchDistance = (p0 - p1).distance;
      _prevPinchFocal = mid;
    } else {
      _twoFingerWasPinchOrPan = true;
    }
  }

  void _onPointerMove(PointerMoveEvent event, Size viewportSize) {
    _lastViewportSize = viewportSize;
    final ptr = _pointers[event.pointer];
    if (ptr == null) return;
    final prevPos = ptr.lastPos;
    ptr.lastPos = event.localPosition;

    if (_pointers.length == 2 && _twoFingerActive) {
      final pts = _pointers.values.toList();
      final p0 = pts[0].lastPos;
      final p1 = pts[1].lastPos;
      final currDist = (p0 - p1).distance;
      final currFocal = (p0 + p1) / 2.0;

      final distDelta = (currDist - _prevPinchDistance).abs();
      final focalDelta = (currFocal - _prevPinchFocal).distance;
      _twoFingerAccumulatedMove += distDelta + focalDelta;

      if (_twoFingerAccumulatedMove > 6.0) {
        _twoFingerWasPinchOrPan = true;
        final scaleFactor =
            (_prevPinchDistance > 10.0 && currDist > 10.0) ? (currDist / _prevPinchDistance) : 1.0;
        setState(() {
          _viewport = _viewport.applyPinchPan(
            scaleFactor: scaleFactor,
            prevFocal: _prevPinchFocal,
            currFocal: currFocal,
            viewportSize: viewportSize,
          );
        });
        _prevPinchDistance = currDist;
        _prevPinchFocal = currFocal;
      }
      return;
    }

    if (_pointers.length == 1 && event.pointer == _primaryPointerId && !_twoFingerActive) {
      if (_panMode) {
        final delta = event.localPosition - prevPos;
        setState(() {
          _viewport = ViewportTransformState(
            scale: _viewport.scale,
            offset: ViewportTransformState.clampOffset(
              _viewport.offset + delta,
              _viewport.scale,
              viewportSize,
            ),
          );
        });
        return;
      }

      if (_rightClickMode) return;

      if (!_leftButtonDown && (event.localPosition - ptr.downPos).distance > 6.0) {
        _flushPendingDown(viewportSize);
      }
      if (_leftButtonDown) {
        _sendPointerAtViewportPos('move', event.localPosition, viewportSize);
      }
    }
  }

  void _onPointerUpOrCancel(PointerEvent event, Size viewportSize, {bool cancelled = false}) {
    final ptr = _pointers.remove(event.pointer);
    if (ptr == null) return;

    if (_twoFingerActive) {
      if (_pointers.isEmpty) {
        final elapsedMs = _twoFingerStartTime != null
            ? DateTime.now().difference(_twoFingerStartTime!).inMilliseconds
            : 9999;
        if (!cancelled &&
            !_twoFingerWasPinchOrPan &&
            elapsedMs <= 450 &&
            _twoFingerAccumulatedMove <= 24.0) {
          _sendPointerAtViewportPos('right_click', _twoFingerStartMidpoint, viewportSize);
          HapticFeedback.lightImpact();
          _showTapFeedback(_twoFingerStartMidpoint, isRightClick: true);
        }
        _twoFingerActive = false;
        _twoFingerWasPinchOrPan = false;
        _primaryPointerId = null;
      }
      return;
    }

    if (event.pointer == _primaryPointerId) {
      _pendingDownTimer?.cancel();
      _pendingDownTimer = null;

      if (!cancelled && _rightClickMode && !_panMode) {
        _sendPointerAtViewportPos('right_click', event.localPosition, viewportSize);
        HapticFeedback.lightImpact();
        _showTapFeedback(event.localPosition, isRightClick: true);
      } else if (!_panMode && !cancelled) {
        if (_leftButtonDown) {
          _sendPointerAtViewportPos('up', event.localPosition, viewportSize);
          _leftButtonDown = false;
        } else if (_pendingDownPos != null) {
          _sendPointerAtViewportPos('down', event.localPosition, viewportSize);
          _sendPointerAtViewportPos('up', event.localPosition, viewportSize);
          _showTapFeedback(event.localPosition, isRightClick: false);
        }
      } else if (_leftButtonDown) {
        _sendPointerAtViewportPos('up', event.localPosition, viewportSize);
        _leftButtonDown = false;
      }
      _pendingDownPos = null;
      _primaryPointerId = null;
    }
  }

  Future<void> _showKeyboardDialog() async {
    final controller = TextEditingController();
    final speech = stt.SpeechToText();
    bool listening = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('พิมพ์ / พูดส่งข้อความเข้าคอม'),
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
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('ปิด')),
            FilledButton(
              onPressed: () {
                if (controller.text.isNotEmpty) {
                  _sendInput({'type': 'text', 'text': controller.text});
                }
                Navigator.of(ctx).pop();
              },
              child: const Text('ส่งข้อความ'),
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
              Text('ตั้งค่าภาพและการควบคุม', style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.hd, size: 16),
                    label: const Text('ชัดเท่าจอจริง (100%)'),
                    onPressed: () {
                      setModalState(() {
                        _scale = 1.0;
                        _quality = 92;
                        _fps = 18;
                      });
                      setState(() {
                        _scale = 1.0;
                        _quality = 92;
                        _fps = 18;
                      });
                      _sendInput({'type': 'config', 'fps': _fps, 'quality': _quality, 'scale': _scale});
                    },
                  ),
                  ActionChip(
                    label: const Text('สมดุล (75%)'),
                    onPressed: () {
                      setModalState(() {
                        _scale = 0.75;
                        _quality = 75;
                        _fps = 20;
                      });
                      setState(() {
                        _scale = 0.75;
                        _quality = 75;
                        _fps = 20;
                      });
                      _sendInput({'type': 'config', 'fps': _fps, 'quality': _quality, 'scale': _scale});
                    },
                  ),
                  ActionChip(
                    label: const Text('ลื่น/ประหยัดเน็ต'),
                    onPressed: () {
                      setModalState(() {
                        _scale = 0.5;
                        _quality = 55;
                        _fps = 25;
                      });
                      setState(() {
                        _scale = 0.5;
                        _quality = 55;
                        _fps = 25;
                      });
                      _sendInput({'type': 'config', 'fps': _fps, 'quality': _quality, 'scale': _scale});
                    },
                  ),
                ],
              ),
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
              Text('ความคมชัด (Quality): $_quality% (${_quality >= 80 ? "4:4:4 ชัดคม" : "มาตรฐาน"})'),
              Slider(
                value: _quality.toDouble(),
                min: 30,
                max: 98,
                divisions: 17,
                onChanged: (v) {
                  setModalState(() => _quality = v.round());
                  setState(() => _quality = v.round());
                  _sendInput({'type': 'config', 'fps': _fps, 'quality': _quality, 'scale': _scale});
                },
              ),
              Text('ความละเอียดจอ (Scale): ${(_scale * 100).round()}%'),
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

  Widget _buildControlChips({bool compact = false}) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 8, vertical: 4),
      child: Row(
        children: [
          FilterChip(
            visualDensity: VisualDensity.compact,
            selected: _rightClickMode,
            selectedColor: Colors.amber.shade700,
            avatar: Icon(
              Icons.mouse,
              size: 16,
              color: _rightClickMode ? Colors.black : Colors.amberAccent,
            ),
            label: Text(
              _rightClickMode ? 'คลิกขวา: เปิด' : 'คลิกขวา',
              style: TextStyle(
                fontSize: 12,
                color: _rightClickMode ? Colors.black : null,
                fontWeight: _rightClickMode ? FontWeight.bold : null,
              ),
            ),
            onSelected: _connected
                ? (v) => setState(() {
                      _rightClickMode = v;
                      if (v) _panMode = false;
                    })
                : null,
          ),
          const SizedBox(width: 6),
          FilterChip(
            visualDensity: VisualDensity.compact,
            selected: _panMode,
            selectedColor: Colors.teal.shade700,
            avatar: const Icon(Icons.pan_tool, size: 15),
            label: Text(
              _panMode ? 'เลื่อนจอ: เปิด' : 'เลื่อนจอ',
              style: const TextStyle(fontSize: 12),
            ),
            onSelected: _connected
                ? (v) => setState(() {
                      _panMode = v;
                      if (v) _rightClickMode = false;
                    })
                : null,
          ),
          const SizedBox(width: 6),
          ActionChip(
            visualDensity: VisualDensity.compact,
            avatar: const Icon(Icons.zoom_out, size: 16),
            label: const Text('-', style: TextStyle(fontSize: 12)),
            onPressed: _connected ? () => _zoomBy(1 / 1.35) : null,
          ),
          const SizedBox(width: 4),
          ActionChip(
            visualDensity: VisualDensity.compact,
            label: Text(
              '${_viewport.scale.toStringAsFixed(1)}x',
              style: const TextStyle(fontSize: 12, color: Colors.tealAccent),
            ),
            onPressed: _connected ? _resetZoom : null,
          ),
          const SizedBox(width: 4),
          ActionChip(
            visualDensity: VisualDensity.compact,
            avatar: const Icon(Icons.zoom_in, size: 16),
            label: const Text('+', style: TextStyle(fontSize: 12)),
            onPressed: _connected ? () => _zoomBy(1.35) : null,
          ),
          const SizedBox(width: 6),
          ActionChip(
            visualDensity: VisualDensity.compact,
            avatar: const Icon(Icons.keyboard, size: 16),
            label: const Text('พิมพ์/พูด', style: TextStyle(fontSize: 12)),
            onPressed: _connected ? _showKeyboardDialog : null,
          ),
          const SizedBox(width: 6),
          ActionChip(
            visualDensity: VisualDensity.compact,
            avatar: const Icon(Icons.arrow_back, size: 16),
            label: const Text('Back', style: TextStyle(fontSize: 12)),
            onPressed: _connected ? () => _sendInput({'type': 'key', 'key': 'escape'}) : null,
          ),
          const SizedBox(width: 6),
          ActionChip(
            visualDensity: VisualDensity.compact,
            avatar: const Icon(Icons.tune, size: 16),
            label: const Text('ภาพ', style: TextStyle(fontSize: 12)),
            onPressed: _showQualitySheet,
          ),
        ],
      ),
    );
  }

  Widget _buildViewport() {
    if (_latestFrame == null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.touch_app, size: 56, color: Colors.white38),
          const SizedBox(height: 12),
          const Text(
            'Tap & Drag Remote Screen (Emulator Ready)',
            style: TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 6),
          const Text(
            'กดปุ่ม "แนวนอน" เพื่อขยายเต็มจอ • กด "คลิกขวา" เพื่อสลับคลิกขวา',
            style: TextStyle(color: Colors.tealAccent, fontSize: 12),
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
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportSize = Size(constraints.maxWidth, constraints.maxHeight);
        _lastViewportSize = viewportSize;
        final fitted = ViewportTransformState.computeFittedRect(viewportSize, _aspectRatio);

        final matrix = Matrix4.identity()
          ..translateByDouble(_viewport.offset.dx, _viewport.offset.dy, 0.0, 1.0)
          ..scaleByDouble(_viewport.scale, _viewport.scale, 1.0, 1.0);

        return ClipRect(
          child: Stack(
            children: [
              Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) => _onPointerDown(e, viewportSize),
                onPointerMove: (e) => _onPointerMove(e, viewportSize),
                onPointerUp: (e) => _onPointerUpOrCancel(e, viewportSize),
                onPointerCancel: (e) => _onPointerUpOrCancel(e, viewportSize, cancelled: true),
                child: Transform(
                  transform: matrix,
                  child: SizedBox(
                    width: viewportSize.width,
                    height: viewportSize.height,
                    child: Stack(
                      children: [
                        Positioned(
                          left: fitted.left,
                          top: fitted.top,
                          width: fitted.width,
                          height: fitted.height,
                          child: Image.memory(
                            _latestFrame!,
                            fit: BoxFit.fill,
                            gaplessPlayback: true,
                            filterQuality: FilterQuality.high,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_feedback != null)
                Positioned(
                  left: _feedback!.position.dx - 20,
                  top: _feedback!.position.dy - 20,
                  child: IgnorePointer(
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _feedback!.isRightClick ? Colors.amberAccent : Colors.tealAccent,
                          width: 2.5,
                        ),
                        color: (_feedback!.isRightClick ? Colors.amberAccent : Colors.tealAccent)
                            .withValues(alpha: 0.2),
                      ),
                      alignment: Alignment.center,
                      child: _feedback!.isRightClick
                          ? const Text(
                              'R',
                              style: TextStyle(
                                color: Colors.amberAccent,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            )
                          : null,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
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
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 6, 8, 2),
                      child: Row(
                        children: [
                          Icon(
                            _connected ? Icons.circle : Icons.circle_outlined,
                            size: 10,
                            color: _connected ? Colors.greenAccent : Colors.grey,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _rightClickMode
                                  ? 'โหมดคลิกขวา (แตะเพื่อคลิกขวา)'
                                  : (_panMode ? 'โหมดเลื่อนจอ (Pan)' : _statusText),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                            ),
                            onPressed: _toggleLandscape,
                            icon: const Icon(Icons.screen_rotation, size: 16),
                            label: Text(_landscape ? 'แนวตั้ง' : 'แนวนอน', style: const TextStyle(fontSize: 12)),
                          ),
                          const SizedBox(width: 6),
                          IconButton(
                            tooltip: 'เต็มจอ',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.fullscreen, size: 22),
                            onPressed: _connected ? () => _setFullscreen(true) : null,
                          ),
                          FilledButton.tonal(
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                            ),
                            onPressed: _connected ? _disconnect : _connect,
                            child: Text(_connected ? 'Stop' : 'Connect', style: const TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                    ),
                    _buildControlChips(),
                  ],
                ),
              ),
            Expanded(
              child: Container(
                color: Colors.black,
                alignment: Alignment.center,
                child: _buildViewport(),
              ),
            ),
          ],
        ),
        if (_fullscreen)
          Positioned(
            top: 6,
            left: 6,
            right: 6,
            child: Opacity(
              opacity: 0.85,
              child: Material(
                color: Colors.black87,
                borderRadius: BorderRadius.circular(12),
                child: Row(
                  children: [
                    Expanded(child: _buildControlChips(compact: true)),
                    IconButton(
                      tooltip: _landscape ? 'แนวตั้ง' : 'แนวนอน',
                      icon: const Icon(Icons.screen_rotation, size: 18, color: Colors.white),
                      onPressed: _toggleLandscape,
                    ),
                    IconButton(
                      tooltip: 'ออกเต็มจอ',
                      icon: const Icon(Icons.fullscreen_exit, size: 20, color: Colors.tealAccent),
                      onPressed: () => _setFullscreen(false),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
