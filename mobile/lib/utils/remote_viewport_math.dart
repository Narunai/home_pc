import 'dart:ui';

class ViewportTransformState {
  final double scale;
  final Offset offset;

  const ViewportTransformState({
    this.scale = 1.0,
    this.offset = Offset.zero,
  });

  static const double minScale = 1.0;
  static const double maxScale = 5.0;

  /// Computes the fitted image rectangle inside [viewportSize] preserving [aspectRatio].
  static Rect computeFittedRect(Size viewportSize, double aspectRatio) {
    if (viewportSize.width <= 0 || viewportSize.height <= 0 || aspectRatio <= 0) {
      return Rect.zero;
    }
    final viewportAspect = viewportSize.width / viewportSize.height;
    double fitW;
    double fitH;
    if (viewportAspect > aspectRatio) {
      fitH = viewportSize.height;
      fitW = fitH * aspectRatio;
    } else {
      fitW = viewportSize.width;
      fitH = fitW / aspectRatio;
    }
    final left = (viewportSize.width - fitW) / 2.0;
    final top = (viewportSize.height - fitH) / 2.0;
    return Rect.fromLTWH(left, top, fitW, fitH);
  }

  /// Clamps [offset] so the transformed viewport never exposes empty voids beyond its edges.
  static Offset clampOffset(Offset rawOffset, double scale, Size viewportSize) {
    if (scale <= 1.0 || viewportSize.width <= 0 || viewportSize.height <= 0) {
      return Offset.zero;
    }
    final minDx = viewportSize.width * (1.0 - scale);
    final minDy = viewportSize.height * (1.0 - scale);
    return Offset(
      rawOffset.dx.clamp(minDx, 0.0),
      rawOffset.dy.clamp(minDy, 0.0),
    );
  }

  /// Applies a pinch zoom and/or pan gesture anchored around [prevFocal] -> [currFocal].
  ViewportTransformState applyPinchPan({
    required double scaleFactor,
    required Offset prevFocal,
    required Offset currFocal,
    required Size viewportSize,
  }) {
    final newScale = (scale * scaleFactor).clamp(minScale, maxScale);
    final focalUnzoomed = (prevFocal - offset) / scale;
    final rawOffset = currFocal - focalUnzoomed * newScale;
    final clamped = clampOffset(rawOffset, newScale, viewportSize);
    return ViewportTransformState(scale: newScale, offset: clamped);
  }

  /// Maps a point in outer viewport coordinates to normalized (0..1, 0..1) PC image coordinates.
  Offset? viewportToNormalized({
    required Offset viewportPoint,
    required Size viewportSize,
    required double aspectRatio,
  }) {
    final fitted = computeFittedRect(viewportSize, aspectRatio);
    if (fitted.width <= 0 || fitted.height <= 0) return null;

    final unzoomed = (viewportPoint - offset) / scale;
    final nx = ((unzoomed.dx - fitted.left) / fitted.width).clamp(0.0, 1.0);
    final ny = ((unzoomed.dy - fitted.top) / fitted.height).clamp(0.0, 1.0);
    return Offset(nx, ny);
  }
}
