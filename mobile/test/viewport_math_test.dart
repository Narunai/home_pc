import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:home_pc_mobile/utils/remote_viewport_math.dart';

void main() {
  test('maps center tap to (0.5, 0.5) at 1x zoom', () {
    const state = ViewportTransformState();
    const viewport = Size(1000, 500);
    final norm = state.viewportToNormalized(
      viewportPoint: const Offset(500, 250),
      viewportSize: viewport,
      aspectRatio: 16 / 9,
    );
    expect(norm, isNotNull);
    expect(norm!.dx, closeTo(0.5, 0.001));
    expect(norm.dy, closeTo(0.5, 0.001));
  });

  test('pinch zoom preserves normalized point under focal point', () {
    const viewport = Size(1000, 500);
    const aspect = 2.0; // exact fit: 1000x500
    const focal = Offset(250, 125); // (0.25, 0.25)

    const initial = ViewportTransformState();
    final before = initial.viewportToNormalized(
      viewportPoint: focal,
      viewportSize: viewport,
      aspectRatio: aspect,
    )!;

    final zoomed = initial.applyPinchPan(
      scaleFactor: 2.5,
      prevFocal: focal,
      currFocal: focal,
      viewportSize: viewport,
    );
    final after = zoomed.viewportToNormalized(
      viewportPoint: focal,
      viewportSize: viewport,
      aspectRatio: aspect,
    )!;

    expect(zoomed.scale, closeTo(2.5, 0.001));
    expect(after.dx, closeTo(before.dx, 0.001));
    expect(after.dy, closeTo(before.dy, 0.001));
  });

  test('zoomed tap in bottom-right corner maps accurately after panning', () {
    const viewport = Size(800, 400);
    const aspect = 2.0; // exact fit 800x400
    // 2x zoom panned all the way to bottom-right (-800, -400)
    const zoomed = ViewportTransformState(scale: 2.0, offset: Offset(-800, -400));

    final norm = zoomed.viewportToNormalized(
      viewportPoint: const Offset(800, 400),
      viewportSize: viewport,
      aspectRatio: aspect,
    )!;
    expect(norm.dx, closeTo(1.0, 0.001));
    expect(norm.dy, closeTo(1.0, 0.001));
  });
}
