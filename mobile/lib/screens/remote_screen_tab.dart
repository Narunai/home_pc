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
  int _quality = 60;
  double _scale = 0.75;
  bool _fullscreen = false;
  bool _landscape = false;
  bool _panMode = false;

  ViewportTransformState _viewport = const ViewportTransformState();

  // Multi-touch gesture tracking (Tap & Drag + 2-finger Right-Click + Pinch-Zoom/Pan)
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

  void _toggleLandscape() {
    final next = !_landscape;
    setState(() => _landscape = next);
    if (next) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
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
    if (_pendingDownPos != null && !_leftButtonDown && !_twoFingerActive && !_panMode) {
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
      if (!_panMode) {
        _pendingDownPos = event.localPosition;
        _pendingDownTimer?.cancel();
        // Short 45ms grace window to cleanly detect 2-finger tap / pinch before left-clicking
        _pendingDownTimer = Timer(const Duration(milliseconds: 45), () {
          if (mounted) _flushPendingDown(viewportSize);
        });
      }
    } else if (_pointers.length == 2) {
      // Cancel pending or accidental brief left-down when second finger lands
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
      // 3+ fingers cancels right-click detection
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

      if (_twoFingerAccumulatedMove > 14.0) {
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
          // 2-finger tap => Right-click at exact zoomed midpoint!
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

      if (!_panMode && !cancelled) {
        if (_leftButtonDown) {
          _sendPointerAtViewportPos('up', event.localPosition, viewportSize);
          _leftButtonDown = false;
        } else if (_pendingDownPos != null) {
          // Quick single tap completed within 45ms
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
              Text('Stream Quality & Controls', style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 8),
              const Text(
                '• แตะ / ลาก 1 นิ้ว = คลิกและลาก (เกม Emulator)\n'
                '• ถ่าง 2 นิ้ว = ซูมและเลื่อนจอ (สูงสุด 5x)\n'
                '• แตะ 2 นิ้วพร้อมกัน = คลิกขวา',
                style: TextStyle(fontSize: 12, color: Colors.white70),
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
            'ถ่าง 2 นิ้วเพื่อซูม • แตะ 2 นิ้วเพื่อคลิกขวา',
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
                            filterQuality: FilterQuality.low,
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
              if (_viewport.scale > 1.05)
                Positioned(
                  bottom: 12,
                  left: 12,
                  child: Material(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(20),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: _resetZoom,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${_viewport.scale.toStringAsFixed(1)}x',
                              style: const TextStyle(color: Colors.tealAccent, fontSize: 12),
                            ),
                            const SizedBox(width: 6),
                            const Icon(Icons.restart_alt, size: 16, color: Colors.white70),
                          ],
                        ),
                      ),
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
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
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
                          _panMode ? 'โหมดเลื่อนจอ (Pan)' : _statusText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      IconButton(
                        tooltip: _panMode ? 'สลับเป็นโหมดแตะ/ลากเกม' : 'สลับเป็นโหมดเลื่อนจอ (Pan)',
                        icon: Icon(
                          _panMode ? Icons.pan_tool : Icons.touch_app,
                          size: 20,
                          color: _panMode ? Colors.amberAccent : null,
                        ),
                        onPressed: _connected ? () => setState(() => _panMode = !_panMode) : null,
                      ),
                      IconButton(
                        tooltip: 'ซูมเข้า (+)',
                        icon: const Icon(Icons.zoom_in, size: 20),
                        onPressed: _connected ? () => _zoomBy(1.4) : null,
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
                        tooltip: 'หมุนแนวนอน/แนวตั้ง',
                        icon: Icon(
                          Icons.screen_rotation,
                          size: 20,
                          color: _landscape ? Colors.tealAccent : null,
                        ),
                        onPressed: _toggleLandscape,
                      ),
                      IconButton(
                        tooltip: 'Quality & FPS',
                        icon: const Icon(Icons.tune, size: 20),
                        onPressed: _showQualitySheet,
                      ),
                      IconButton(
                        tooltip: 'Fullscreen',
                        icon: const Icon(Icons.fullscreen, size: 20),
                        onPressed: _connected ? () => _setFullscreen(true) : null,
                      ),
                      IconButton.filledTonal(
                        tooltip: _connected ? 'Disconnect' : 'Connect',
                        onPressed: _connected ? _disconnect : _connect,
                        icon: Icon(_connected ? Icons.stop : Icons.play_arrow, size: 20),
                      ),
                    ],
                  ),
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
            top: 8,
            right: 8,
            child: Opacity(
              opacity: 0.78,
              child: Row(
                children: [
                  IconButton.filledTonal(
                    tooltip: _panMode ? 'แตะ/ลาก' : 'เลื่อนจอ (Pan)',
                    icon: Icon(
                      _panMode ? Icons.pan_tool : Icons.touch_app,
                      size: 18,
                      color: _panMode ? Colors.amberAccent : null,
                    ),
                    onPressed: () => setState(() => _panMode = !_panMode),
                  ),
                  const SizedBox(width: 4),
                  IconButton.filledTonal(
                    tooltip: 'ซูมเข้า',
                    icon: const Icon(Icons.zoom_in, size: 18),
                    onPressed: () => _zoomBy(1.4),
                  ),
                  const SizedBox(width: 4),
                  IconButton.filledTonal(
                    tooltip: 'Keyboard / Voice',
                    icon: const Icon(Icons.keyboard, size: 18),
                    onPressed: _showKeyboardDialog,
                  ),
                  const SizedBox(width: 4),
                  IconButton.filledTonal(
                    tooltip: 'Back (ESC)',
                    icon: const Icon(Icons.arrow_back, size: 18),
                    onPressed: () => _sendInput({'type': 'key', 'key': 'escape'}),
                  ),
                  const SizedBox(width: 4),
                  IconButton.filledTonal(
                    tooltip: 'หมุนจอ',
                    icon: const Icon(Icons.screen_rotation, size: 18),
                    onPressed: _toggleLandscape,
                  ),
                  const SizedBox(width: 4),
                  IconButton.filledTonal(
                    tooltip: 'ออกเต็มจอ',
                    icon: const Icon(Icons.fullscreen_exit, size: 18),
                    onPressed: () => _setFullscreen(false),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
