import 'dart:collection';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Offset;
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

enum ScanFilterMode {
  enhance,
  bwCrisp,
  lighten,
  original,
}

class DetectedDocumentQuad {
  /// Normalized 0..1 corners ordered strictly [TL, TR, BR, BL]
  /// relative to the EXIF-baked + rotated image.
  final List<Offset> corners;
  final bool confident;
  final int imageWidth;
  final int imageHeight;
  final Uint8List previewBytes;

  const DetectedDocumentQuad({
    required this.corners,
    required this.confident,
    required this.imageWidth,
    required this.imageHeight,
    required this.previewBytes,
  });
}

class ProcessedDocumentResult {
  final Uint8List cleanedImageBytes;
  final Uint8List warpedOriginalBytes;
  final List<Offset> detectedCorners; // Normalized 0..1: TL, TR, BR, BL
  final int width;
  final int height;
  final ScanFilterMode filterMode;

  const ProcessedDocumentResult({
    required this.cleanedImageBytes,
    required this.warpedOriginalBytes,
    required this.detectedCorners,
    required this.width,
    required this.height,
    this.filterMode = ScanFilterMode.enhance,
  });
}

class _ComponentStats {
  final int label;
  final int area;
  final int minX;
  final int minY;
  final int maxX;
  final int maxY;
  final double centroidX;
  final double centroidY;
  final bool containsCenter;

  const _ComponentStats({
    required this.label,
    required this.area,
    required this.minX,
    required this.minY,
    required this.maxX,
    required this.maxY,
    required this.centroidX,
    required this.centroidY,
    required this.containsCenter,
  });
}

class _QuadDetection {
  final List<Offset> corners;
  final bool confident;

  const _QuadDetection(this.corners, this.confident);
}

class DocumentProcessorService {
  static const List<Offset> defaultCorners = [
    Offset(0.04, 0.04),
    Offset(0.96, 0.04),
    Offset(0.96, 0.96),
    Offset(0.04, 0.96),
  ];

  /// Decodes raw camera/gallery bytes, bakes EXIF orientation + optional [quarterTurns],
  /// produces a display-matched preview JPEG, and automatically detects the 4 paper corners.
  static Future<DetectedDocumentQuad> detectDocumentCorners(
    Uint8List rawBytes, {
    int quarterTurns = 0,
  }) {
    return compute(_detectCornersInIsolate, {
      'rawBytes': rawBytes,
      'quarterTurns': quarterTurns,
    });
  }

  /// Automatically detects paper edges (unless [customCorners] is provided), crops & warps
  /// perspective, and applies the selected CamScanner-style [filterMode] while preserving
  /// colored signatures, stamps, and faint dot-matrix text.
  static Future<ProcessedDocumentResult> processScannedPage(
    Uint8List rawBytes, {
    List<Offset>? customCorners,
    int quarterTurns = 0,
    ScanFilterMode filterMode = ScanFilterMode.enhance,
    bool? enhanceReadability,
  }) {
    final effectiveMode = (enhanceReadability == false && filterMode == ScanFilterMode.enhance)
        ? ScanFilterMode.original
        : filterMode;

    return compute(_processInIsolate, {
      'rawBytes': rawBytes,
      'corners': customCorners?.map((o) => [o.dx, o.dy]).toList(),
      'quarterTurns': quarterTurns,
      'filterMode': effectiveMode.index,
    });
  }

  /// Applies [filterMode] directly to an already perspective-warped image without re-warping.
  static Future<Uint8List> applyFilterToWarped(
    Uint8List warpedBytes, {
    required ScanFilterMode filterMode,
  }) {
    return compute(_applyFilterInIsolate, {
      'warpedBytes': warpedBytes,
      'filterMode': filterMode.index,
    });
  }

  /// Crops the top 42% invoice header (excluding side tractor-feed holes), upscales to
  /// ~1800px width, applies gentle non-bloating illumination normalization (or keeps [enhanced]),
  /// and adds a 24px white margin for high-accuracy OCR on dot-matrix invoice numbers.
  static Future<Uint8List> buildOcrHeaderCrop(
    Uint8List warpedBytes, {
    bool enhanced = false,
  }) {
    return compute(_buildOcrHeaderInIsolate, {
      'warpedBytes': warpedBytes,
      'enhanced': enhanced,
    });
  }

  /// Ensures any 4 corner points are ordered strictly [TL, TR, BR, BL].
  static List<Offset> orderCorners(List<Offset> pts) {
    if (pts.length != 4) return defaultCorners;
    final clamped = pts
        .map((p) => Offset(p.dx.clamp(0.0, 1.0), p.dy.clamp(0.0, 1.0)))
        .toList();
    final byY = List<Offset>.from(clamped)..sort((a, b) => a.dy.compareTo(b.dy));
    final top = [byY[0], byY[1]]..sort((a, b) => a.dx.compareTo(b.dx));
    final bot = [byY[2], byY[3]]..sort((a, b) => a.dx.compareTo(b.dx));
    return [top[0], top[1], bot[1], bot[0]];
  }

  static img.Image _decodeAndOrient(Uint8List rawBytes, int quarterTurns, {int maxEdge = 2600}) {
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) {
      throw StateError('Unable to decode image bytes');
    }
    img.Image oriented = img.bakeOrientation(decoded);
    final turns = ((quarterTurns % 4) + 4) % 4;
    if (turns != 0) {
      oriented = img.copyRotate(oriented, angle: turns * 90);
    }
    if (oriented.width > maxEdge || oriented.height > maxEdge) {
      oriented = oriented.width >= oriented.height
          ? img.copyResize(oriented, width: maxEdge, interpolation: img.Interpolation.linear)
          : img.copyResize(oriented, height: maxEdge, interpolation: img.Interpolation.linear);
    }
    return oriented;
  }

  static DetectedDocumentQuad _detectCornersInIsolate(Map<String, dynamic> args) {
    final Uint8List rawBytes = args['rawBytes'] as Uint8List;
    final int quarterTurns = args['quarterTurns'] as int? ?? 0;

    try {
      final oriented = _decodeAndOrient(rawBytes, quarterTurns, maxEdge: 2200);
      final detection = _detectPaperQuad(oriented);

      final img.Image previewImg;
      if (oriented.width > 1080 || oriented.height > 1080) {
        previewImg = oriented.width >= oriented.height
            ? img.copyResize(oriented, width: 1080, interpolation: img.Interpolation.linear)
            : img.copyResize(oriented, height: 1080, interpolation: img.Interpolation.linear);
      } else {
        previewImg = oriented;
      }

      final previewBytes = Uint8List.fromList(img.encodeJpg(previewImg, quality: 86));
      return DetectedDocumentQuad(
        corners: detection.corners,
        confident: detection.confident,
        imageWidth: previewImg.width,
        imageHeight: previewImg.height,
        previewBytes: previewBytes,
      );
    } catch (_) {
      return DetectedDocumentQuad(
        corners: defaultCorners,
        confident: false,
        imageWidth: 0,
        imageHeight: 0,
        previewBytes: rawBytes,
      );
    }
  }

  static ProcessedDocumentResult _processInIsolate(Map<String, dynamic> args) {
    final Uint8List rawBytes = args['rawBytes'] as Uint8List;
    final List<dynamic>? rawCorners = args['corners'] as List<dynamic>?;
    final int quarterTurns = args['quarterTurns'] as int? ?? 0;
    final int modeIdx = (args['filterMode'] as int? ?? 0).clamp(0, ScanFilterMode.values.length - 1);
    final ScanFilterMode filterMode = ScanFilterMode.values[modeIdx];

    img.Image oriented;
    try {
      oriented = _decodeAndOrient(rawBytes, quarterTurns, maxEdge: 2600);
    } catch (_) {
      return ProcessedDocumentResult(
        cleanedImageBytes: rawBytes,
        warpedOriginalBytes: rawBytes,
        detectedCorners: defaultCorners,
        width: 0,
        height: 0,
        filterMode: filterMode,
      );
    }

    final List<Offset> corners;
    if (rawCorners != null && rawCorners.length == 4) {
      corners = orderCorners(
        rawCorners.map((e) => Offset((e[0] as num).toDouble(), (e[1] as num).toDouble())).toList(),
      );
    } else {
      corners = _detectPaperQuad(oriented).corners;
    }

    final img.Image warped = _perspectiveWarp(oriented, corners);
    final Uint8List warpedOriginalBytes = Uint8List.fromList(img.encodeJpg(warped, quality: 92));
    final img.Image filtered = _applyScanFilter(warped, filterMode);
    final Uint8List cleanedBytes = filterMode == ScanFilterMode.original
        ? warpedOriginalBytes
        : Uint8List.fromList(img.encodeJpg(filtered, quality: 90));

    return ProcessedDocumentResult(
      cleanedImageBytes: cleanedBytes,
      warpedOriginalBytes: warpedOriginalBytes,
      detectedCorners: corners,
      width: filtered.width,
      height: filtered.height,
      filterMode: filterMode,
    );
  }

  static Uint8List _applyFilterInIsolate(Map<String, dynamic> args) {
    final Uint8List warpedBytes = args['warpedBytes'] as Uint8List;
    final int modeIdx = (args['filterMode'] as int? ?? 0).clamp(0, ScanFilterMode.values.length - 1);
    final ScanFilterMode filterMode = ScanFilterMode.values[modeIdx];
    if (filterMode == ScanFilterMode.original) return warpedBytes;

    final decoded = img.decodeImage(warpedBytes);
    if (decoded == null) return warpedBytes;
    final filtered = _applyScanFilter(decoded, filterMode);
    return Uint8List.fromList(img.encodeJpg(filtered, quality: 90));
  }

  static Uint8List _buildOcrHeaderInIsolate(Map<String, dynamic> args) {
    final Uint8List warpedBytes = args['warpedBytes'] as Uint8List;
    final bool enhanced = args['enhanced'] as bool? ?? false;

    final decoded = img.decodeImage(warpedBytes);
    if (decoded == null) return warpedBytes;

    final int cropX = (decoded.width * 0.08).round().clamp(0, decoded.width - 10);
    final int cropW = (decoded.width * 0.84).round().clamp(10, decoded.width - cropX);
    final int cropH = (decoded.height * 0.42).round().clamp(10, decoded.height);

    img.Image header = img.copyCrop(decoded, x: cropX, y: 0, width: cropW, height: cropH);
    if (header.width < 1800) {
      header = img.copyResize(header, width: 1800, interpolation: img.Interpolation.linear);
    }

    if (!enhanced) {
      header = _applyOcrCleanFilter(header);
    }

    const int pad = 24;
    final img.Image padded = img.Image(
      width: header.width + pad * 2,
      height: header.height + pad * 2,
    );
    img.fill(padded, color: img.ColorRgb8(255, 255, 255));
    img.compositeImage(padded, header, dstX: pad, dstY: pad);

    return Uint8List.fromList(img.encodeJpg(padded, quality: 92));
  }

  // ---------------------------------------------------------------------------
  // 1. Paper Quad Auto-Detection (Otsu + Morphology + Connected Components + Hull)
  // ---------------------------------------------------------------------------

  static _QuadDetection _detectPaperQuad(img.Image src) {
    try {
      const int targetLong = 280;
      final img.Image small = src.width >= src.height
          ? img.copyResize(src, width: targetLong, interpolation: img.Interpolation.linear)
          : img.copyResize(src, height: targetLong, interpolation: img.Interpolation.linear);

      final int w = small.width;
      final int h = small.height;
      final int n = w * h;
      if (w < 24 || h < 24) return const _QuadDetection(defaultCorners, false);

      final Uint8List rgb = small.getBytes(order: img.ChannelOrder.rgb);
      final Int32List lum = Int32List(n);
      final Int32List sat = Int32List(n);

      for (int i = 0, j = 0; i < n; i++, j += 3) {
        final int r = rgb[j];
        final int g = rgb[j + 1];
        final int b = rgb[j + 2];
        lum[i] = (77 * r + 150 * g + 29 * b) >> 8;
        final int maxC = math.max(r, math.max(g, b));
        final int minC = math.min(r, math.min(g, b));
        sat[i] = maxC - minC;
      }

      // 3x3 box-smoothed luminance & saturation to keep paper edges crisp
      final Int32List smoothLum = _boxBlurInt(lum, w, h, 1);
      final Int32List smoothSat = _boxBlurInt(sat, w, h, 1);

      // Paper whiteness score: bright & neutral surfaces score high
      final Uint8List score = Uint8List(n);
      for (int i = 0; i < n; i++) {
        final int s = (smoothLum[i] - ((smoothSat[i] * 45) ~/ 100)).clamp(0, 255);
        score[i] = s;
      }

      // Otsu threshold on score
      final _OtsuResult otsu = _computeOtsu(score);
      if (otsu.fgMean - otsu.bgMean >= 18.0) {
        final int midThr = (otsu.bgMean + (otsu.fgMean - otsu.bgMean) * 0.62).round();
        final int thr = math.max(otsu.threshold, midThr).clamp(10, 245);
        Uint8List mask = Uint8List(n);
        for (int i = 0; i < n; i++) {
          mask[i] = score[i] >= thr ? 1 : 0;
        }

        // Light opening (radius 1) detaches bridges to nearby bright bezels/desks
        // without bloating paper borders; convex hull bridges edge perforations.
        mask = _erodeMask(mask, w, h, 1);
        mask = _dilateMask(mask, w, h, 1);
        mask = _dilateMask(mask, w, h, 1);
        mask = _erodeMask(mask, w, h, 1);

        final _QuadDetection? compQuad = _extractQuadFromMask(mask, w, h);
        if (compQuad != null) {
          return compQuad;
        }
      }

      // Edge-gradient fallback when contrast with table is low/bright
      final _QuadDetection? edgeQuad = _edgeFallbackQuad(smoothLum, w, h);
      if (edgeQuad != null) {
        return edgeQuad;
      }

      return const _QuadDetection(defaultCorners, false);
    } catch (_) {
      return const _QuadDetection(defaultCorners, false);
    }
  }

  static _QuadDetection? _extractQuadFromMask(Uint8List mask, int w, int h) {
    final int n = w * h;
    final Int32List labels = Int32List(n);
    final List<_ComponentStats> components = [];
    final Queue<int> queue = Queue<int>();
    int currentLabel = 0;

    final int cx0 = (w * 0.38).round();
    final int cx1 = (w * 0.62).round();
    final int cy0 = (h * 0.38).round();
    final int cy1 = (h * 0.62).round();

    for (int idx = 0; idx < n; idx++) {
      if (mask[idx] == 0 || labels[idx] != 0) continue;
      currentLabel++;
      labels[idx] = currentLabel;
      queue.add(idx);

      int area = 0;
      int minX = w, maxX = 0, minY = h, maxY = 0;
      double sumX = 0, sumY = 0;
      bool hitsCenter = false;

      while (queue.isNotEmpty) {
        final int p = queue.removeFirst();
        final int px = p % w;
        final int py = p ~/ w;
        area++;
        if (px < minX) minX = px;
        if (px > maxX) maxX = px;
        if (py < minY) minY = py;
        if (py > maxY) maxY = py;
        sumX += px;
        sumY += py;
        if (px >= cx0 && px <= cx1 && py >= cy0 && py <= cy1) {
          hitsCenter = true;
        }

        if (px > 0) {
          final int nb = p - 1;
          if (mask[nb] != 0 && labels[nb] == 0) {
            labels[nb] = currentLabel;
            queue.add(nb);
          }
        }
        if (px + 1 < w) {
          final int nb = p + 1;
          if (mask[nb] != 0 && labels[nb] == 0) {
            labels[nb] = currentLabel;
            queue.add(nb);
          }
        }
        if (py > 0) {
          final int nb = p - w;
          if (mask[nb] != 0 && labels[nb] == 0) {
            labels[nb] = currentLabel;
            queue.add(nb);
          }
        }
        if (py + 1 < h) {
          final int nb = p + w;
          if (mask[nb] != 0 && labels[nb] == 0) {
            labels[nb] = currentLabel;
            queue.add(nb);
          }
        }
      }

      final double areaRatio = area / n;
      if (areaRatio < 0.10 || areaRatio > 0.96) continue;

      components.add(_ComponentStats(
        label: currentLabel,
        area: area,
        minX: minX,
        minY: minY,
        maxX: maxX,
        maxY: maxY,
        centroidX: sumX / area,
        centroidY: sumY / area,
        containsCenter: hitsCenter,
      ));
    }

    if (components.isEmpty) return null;

    _ComponentStats? best;
    double bestScore = -1.0;
    for (final c in components) {
      final double areaRatio = c.area / n;
      final double bboxArea = math.max(1.0, ((c.maxX - c.minX + 1) * (c.maxY - c.minY + 1)).toDouble());
      final double rectangularity = (c.area / bboxArea).clamp(0.0, 1.0);
      final double dx = (c.centroidX / w) - 0.5;
      final double dy = (c.centroidY / h) - 0.5;
      final double centerDist = math.sqrt(dx * dx + dy * dy);
      final double compScore = areaRatio *
          (0.4 + 0.6 * rectangularity) *
          math.max(0.25, 1.25 - centerDist) *
          (c.containsCenter ? 1.6 : 0.6);

      if (compScore > bestScore) {
        bestScore = compScore;
        best = c;
      }
    }

    if (best == null) return null;

    // Collect boundary pixels of winning component
    final int winLabel = best.label;
    final List<Offset> boundary = [];
    for (int y = 0; y < h; y++) {
      final int row = y * w;
      for (int x = 0; x < w; x++) {
        final int idx = row + x;
        if (labels[idx] != winLabel) continue;
        final bool isBoundary = x == 0 ||
            y == 0 ||
            x == w - 1 ||
            y == h - 1 ||
            labels[idx - 1] != winLabel ||
            labels[idx + 1] != winLabel ||
            labels[idx - w] != winLabel ||
            labels[idx + w] != winLabel;
        if (isBoundary) {
          boundary.add(Offset(x.toDouble(), y.toDouble()));
        }
      }
    }

    if (boundary.length < 16) return null;

    final List<Offset> hull = _convexHull(boundary);
    if (hull.length < 4) return null;

    List<Offset> quadPx = _simplifyHullToQuad(hull);
    if (quadPx.length != 4) return null;

    // Sub-pixel orthogonal line refinement against component boundary pixels
    quadPx = _refineQuadWithBoundaryInliers(quadPx, boundary, w.toDouble(), h.toDouble());

    final List<Offset> normalized = orderCorners(
      quadPx.map((p) => Offset((p.dx / (w - 1)).clamp(0.0, 1.0), (p.dy / (h - 1)).clamp(0.0, 1.0))).toList(),
    );

    if (!_isValidPaperQuad(normalized)) return null;
    return _QuadDetection(normalized, true);
  }

  static _QuadDetection? _edgeFallbackQuad(Int32List smoothLum, int w, int h) {
    // Compute Sobel gradient magnitude
    final Float32List grad = Float32List(w * h);
    double maxGrad = 1.0;
    for (int y = 1; y < h - 1; y++) {
      final int row = y * w;
      for (int x = 1; x < w - 1; x++) {
        final int tl = smoothLum[row - w + x - 1];
        final int tc = smoothLum[row - w + x];
        final int tr = smoothLum[row - w + x + 1];
        final int ml = smoothLum[row + x - 1];
        final int mr = smoothLum[row + x + 1];
        final int bl = smoothLum[row + w + x - 1];
        final int bc = smoothLum[row + w + x];
        final int br = smoothLum[row + w + x + 1];
        final int gx = (-tl + tr - 2 * ml + 2 * mr - bl + br).abs();
        final int gy = (-tl - 2 * tc - tr + bl + 2 * bc + br).abs();
        final double g = (gx + gy).toDouble();
        grad[row + x] = g;
        if (g > maxGrad) maxGrad = g;
      }
    }

    // Scan inward from each edge over middle 60% strip
    final double thr = math.max(48.0, maxGrad * 0.22);
    double sumTop = 0, sumBot = 0, sumLeft = 0, sumRight = 0;
    int cntTop = 0, cntBot = 0, cntLeft = 0, cntRight = 0;

    final int xStart = (w * 0.22).round();
    final int xEnd = (w * 0.78).round();
    final int yStart = (h * 0.22).round();
    final int yEnd = (h * 0.78).round();

    for (int x = xStart; x <= xEnd; x += 2) {
      for (int y = 2; y < (h * 0.42).round(); y++) {
        if (grad[y * w + x] >= thr) {
          sumTop += y;
          cntTop++;
          break;
        }
      }
      for (int y = h - 3; y > (h * 0.58).round(); y--) {
        if (grad[y * w + x] >= thr) {
          sumBot += y;
          cntBot++;
          break;
        }
      }
    }
    for (int y = yStart; y <= yEnd; y += 2) {
      for (int x = 2; x < (w * 0.42).round(); x++) {
        if (grad[y * w + x] >= thr) {
          sumLeft += x;
          cntLeft++;
          break;
        }
      }
      for (int x = w - 3; x > (w * 0.58).round(); x--) {
        if (grad[y * w + x] >= thr) {
          sumRight += x;
          cntRight++;
          break;
        }
      }
    }

    if (cntTop < 6 || cntBot < 6 || cntLeft < 6 || cntRight < 6) {
      return null;
    }

    final double topY = (sumTop / cntTop / (h - 1)).clamp(0.01, 0.42);
    final double botY = (sumBot / cntBot / (h - 1)).clamp(0.58, 0.99);
    final double leftX = (sumLeft / cntLeft / (w - 1)).clamp(0.01, 0.42);
    final double rightX = (sumRight / cntRight / (w - 1)).clamp(0.58, 0.99);

    final corners = [
      Offset(leftX, topY),
      Offset(rightX, topY),
      Offset(rightX, botY),
      Offset(leftX, botY),
    ];
    if (!_isValidPaperQuad(corners)) return null;
    return _QuadDetection(corners, true);
  }

  static List<Offset> _convexHull(List<Offset> pts) {
    final sorted = List<Offset>.from(pts)
      ..sort((a, b) => a.dx != b.dx ? a.dx.compareTo(b.dx) : a.dy.compareTo(b.dy));
    if (sorted.length <= 3) return sorted;

    double cross(Offset o, Offset a, Offset b) =>
        (a.dx - o.dx) * (b.dy - o.dy) - (a.dy - o.dy) * (b.dx - o.dx);

    final List<Offset> lower = [];
    for (final p in sorted) {
      while (lower.length >= 2 && cross(lower[lower.length - 2], lower.last, p) <= 0) {
        lower.removeLast();
      }
      lower.add(p);
    }

    final List<Offset> upper = [];
    for (int i = sorted.length - 1; i >= 0; i--) {
      final p = sorted[i];
      while (upper.length >= 2 && cross(upper[upper.length - 2], upper.last, p) <= 0) {
        upper.removeLast();
      }
      upper.add(p);
    }

    lower.removeLast();
    upper.removeLast();
    lower.addAll(upper);
    return lower;
  }

  static List<Offset> _simplifyHullToQuad(List<Offset> hull) {
    final List<Offset> poly = List<Offset>.from(hull);
    while (poly.length > 4) {
      final int m = poly.length;
      int bestCollapseIdx = -1;
      Offset? bestIntersection;
      double bestAddedArea = double.infinity;

      for (int i = 0; i < m; i++) {
        final Offset pPrev = poly[(i - 1 + m) % m];
        final Offset p0 = poly[i];
        final Offset p1 = poly[(i + 1) % m];
        final Offset pNext = poly[(i + 2) % m];

        final Offset? inter = _lineIntersection(pPrev, p0, p1, pNext);
        if (inter == null) continue;

        // Intersection must lie ahead of pPrev->p0 and behind p1->pNext
        final double d1x = p0.dx - pPrev.dx;
        final double d1y = p0.dy - pPrev.dy;
        final double d2x = pNext.dx - p1.dx;
        final double d2y = pNext.dy - p1.dy;
        final double t1 = (inter.dx - p0.dx) * d1x + (inter.dy - p0.dy) * d1y;
        final double t2 = (p1.dx - inter.dx) * d2x + (p1.dy - inter.dy) * d2y;
        if (t1 < -1e-3 || t2 < -1e-3) continue;

        // Signed triangle area of (p0, inter, p1) should be outward (negative for CCW polygon
        // or consistent with polygon winding — check abs area and bounded distance)
        final double area = ((p1.dx - p0.dx) * (inter.dy - p0.dy) -
                (p1.dy - p0.dy) * (inter.dx - p0.dx))
            .abs() *
            0.5;
        final double span = (p1 - p0).distance + 1.0;
        if ((inter - p0).distance > span * 4.5) continue;

        if (area < bestAddedArea) {
          bestAddedArea = area;
          bestCollapseIdx = i;
          bestIntersection = inter;
        }
      }

      if (bestCollapseIdx != -1 && bestIntersection != null) {
        final int nextIdx = (bestCollapseIdx + 1) % poly.length;
        poly[bestCollapseIdx] = bestIntersection;
        poly.removeAt(nextIdx);
      } else {
        // Fallback: drop vertex with smallest interior triangle area
        int dropIdx = 0;
        double minTri = double.infinity;
        for (int i = 0; i < m; i++) {
          final a = poly[(i - 1 + m) % m];
          final b = poly[i];
          final c = poly[(i + 1) % m];
          final tri = ((b.dx - a.dx) * (c.dy - a.dy) - (b.dy - a.dy) * (c.dx - a.dx)).abs();
          if (tri < minTri) {
            minTri = tri;
            dropIdx = i;
          }
        }
        poly.removeAt(dropIdx);
      }
    }
    return poly;
  }

  static List<Offset> _refineQuadWithBoundaryInliers(
    List<Offset> quad,
    List<Offset> boundary,
    double maxW,
    double maxH,
  ) {
    if (quad.length != 4) return quad;

    final List<List<Offset>?> edgeLines = List<List<Offset>?>.filled(4, null);
    for (int e = 0; e < 4; e++) {
      final Offset a = quad[e];
      final Offset b = quad[(e + 1) % 4];
      final double dx = b.dx - a.dx;
      final double dy = b.dy - a.dy;
      final double lenSq = dx * dx + dy * dy;
      if (lenSq < 100.0) {
        edgeLines[e] = [a, b];
        continue;
      }
      final double len = math.sqrt(lenSq);
      final double nx = -dy / len;
      final double ny = dx / len;

      final List<Offset> inliers = [];
      for (final p in boundary) {
        final double vx = p.dx - a.dx;
        final double vy = p.dy - a.dy;
        final double t = (vx * dx + vy * dy) / lenSq;
        if (t < 0.08 || t > 0.92) continue;
        final double perp = (vx * nx + vy * ny).abs();
        if (perp <= 3.5) {
          inliers.add(p);
        }
      }

      if (inliers.length >= 10) {
        edgeLines[e] = _fitLineTLS(inliers) ?? [a, b];
      } else {
        edgeLines[e] = [a, b];
      }
    }

    final List<Offset> refined = [];
    for (int i = 0; i < 4; i++) {
      final prevLine = edgeLines[(i - 1 + 4) % 4]!;
      final currLine = edgeLines[i]!;
      final Offset? inter = _lineIntersection(prevLine[0], prevLine[1], currLine[0], currLine[1]);
      if (inter == null) return quad;
      if ((inter - quad[i]).distance > math.max(maxW, maxH) * 0.10) return quad;
      refined.add(Offset(inter.dx.clamp(0.0, maxW - 1), inter.dy.clamp(0.0, maxH - 1)));
    }
    return refined;
  }

  /// Total-least-squares line fit returning two points on the fitted line.
  static List<Offset>? _fitLineTLS(List<Offset> pts) {
    double mx = 0, my = 0;
    for (final p in pts) {
      mx += p.dx;
      my += p.dy;
    }
    mx /= pts.length;
    my /= pts.length;

    double sxx = 0, syy = 0, sxy = 0;
    for (final p in pts) {
      final dx = p.dx - mx;
      final dy = p.dy - my;
      sxx += dx * dx;
      syy += dy * dy;
      sxy += dx * dy;
    }

    final double trace = sxx + syy;
    final double diff = sxx - syy;
    final double disc = math.sqrt(diff * diff + 4.0 * sxy * sxy);
    final double lambdaMax = 0.5 * (trace + disc);
    if (lambdaMax < 1e-6) return null;

    double vx, vy;
    if (sxy.abs() > 1e-8) {
      vx = lambdaMax - syy;
      vy = sxy;
    } else if (sxx >= syy) {
      vx = 1.0;
      vy = 0.0;
    } else {
      vx = 0.0;
      vy = 1.0;
    }
    final double norm = math.sqrt(vx * vx + vy * vy);
    if (norm < 1e-8) return null;
    vx /= norm;
    vy /= norm;
    return [Offset(mx, my), Offset(mx + vx * 100.0, my + vy * 100.0)];
  }

  static Offset? _lineIntersection(Offset a1, Offset a2, Offset b1, Offset b2) {
    final double x1 = a1.dx, y1 = a1.dy;
    final double x2 = a2.dx, y2 = a2.dy;
    final double x3 = b1.dx, y3 = b1.dy;
    final double x4 = b2.dx, y4 = b2.dy;

    final double denom = (x1 - x2) * (y3 - y4) - (y1 - y2) * (x3 - x4);
    if (denom.abs() < 1e-6) return null;

    final double det1 = x1 * y2 - y1 * x2;
    final double det2 = x3 * y4 - y3 * x4;
    final double px = (det1 * (x3 - x4) - (x1 - x2) * det2) / denom;
    final double py = (det1 * (y3 - y4) - (y1 - y2) * det2) / denom;
    if (!px.isFinite || !py.isFinite) return null;
    return Offset(px, py);
  }

  static bool _isValidPaperQuad(List<Offset> q) {
    if (q.length != 4) return false;

    // Edge lengths >= 0.18
    for (int i = 0; i < 4; i++) {
      final len = (q[(i + 1) % 4] - q[i]).distance;
      if (len < 0.18) return false;
    }

    // Check convexity (consistent cross product sign) and interior angles in [50°, 130°]
    int? sign;
    double area2 = 0.0;
    for (int i = 0; i < 4; i++) {
      final prev = q[(i + 3) % 4];
      final curr = q[i];
      final next = q[(i + 1) % 4];
      final ax = prev.dx - curr.dx;
      final ay = prev.dy - curr.dy;
      final bx = next.dx - curr.dx;
      final by = next.dy - curr.dy;
      final cross = ax * by - ay * bx;
      if (cross.abs() < 1e-5) return false;
      final curSign = cross > 0 ? 1 : -1;
      sign ??= curSign;
      if (sign != curSign) return false;

      final dot = ax * bx + ay * by;
      final mag = math.sqrt((ax * ax + ay * ay) * (bx * bx + by * by));
      if (mag < 1e-6) return false;
      final cosAngle = (dot / mag).clamp(-1.0, 1.0);
      final angleDeg = math.acos(cosAngle) * 180.0 / math.pi;
      if (angleDeg < 50.0 || angleDeg > 130.0) return false;

      area2 += curr.dx * next.dy - next.dx * curr.dy;
    }

    final area = area2.abs() * 0.5;
    return area >= 0.12 && area <= 0.98;
  }

  static _OtsuResult _computeOtsu(Uint8List values) {
    final Int32List hist = Int32List(256);
    for (int i = 0; i < values.length; i++) {
      hist[values[i]]++;
    }
    final int total = values.length;
    double sumAll = 0;
    for (int i = 0; i < 256; i++) {
      sumAll += i * hist[i];
    }

    double sumBg = 0;
    int wBg = 0;
    double maxVar = -1;
    int bestT = 128;
    double bestMuBg = 0;
    double bestMuFg = 255;

    for (int t = 0; t < 256; t++) {
      wBg += hist[t];
      if (wBg == 0) continue;
      final int wFg = total - wBg;
      if (wFg == 0) break;

      sumBg += t * hist[t];
      final double muBg = sumBg / wBg;
      final double muFg = (sumAll - sumBg) / wFg;
      final double betweenVar = wBg.toDouble() * wFg.toDouble() * (muBg - muFg) * (muBg - muFg);
      if (betweenVar > maxVar) {
        maxVar = betweenVar;
        bestT = t;
        bestMuBg = muBg;
        bestMuFg = muFg;
      }
    }
    return _OtsuResult(bestT, bestMuBg, bestMuFg);
  }

  static Int32List _boxBlurInt(Int32List src, int w, int h, int radius) {
    final Int32List tmp = Int32List(w * h);
    final Int32List dst = Int32List(w * h);
    // Horizontal
    for (int y = 0; y < h; y++) {
      final int row = y * w;
      for (int x = 0; x < w; x++) {
        final int x0 = math.max(0, x - radius);
        final int x1 = math.min(w - 1, x + radius);
        int sum = 0;
        for (int k = x0; k <= x1; k++) {
          sum += src[row + k];
        }
        tmp[row + x] = sum ~/ (x1 - x0 + 1);
      }
    }
    // Vertical
    for (int x = 0; x < w; x++) {
      for (int y = 0; y < h; y++) {
        final int y0 = math.max(0, y - radius);
        final int y1 = math.min(h - 1, y + radius);
        int sum = 0;
        for (int k = y0; k <= y1; k++) {
          sum += tmp[k * w + x];
        }
        dst[y * w + x] = sum ~/ (y1 - y0 + 1);
      }
    }
    return dst;
  }

  static Uint8List _dilateMask(Uint8List src, int w, int h, int r) {
    final Uint8List tmp = Uint8List(w * h);
    final Uint8List dst = Uint8List(w * h);
    for (int y = 0; y < h; y++) {
      final int row = y * w;
      for (int x = 0; x < w; x++) {
        final int x0 = math.max(0, x - r);
        final int x1 = math.min(w - 1, x + r);
        int v = 0;
        for (int k = x0; k <= x1; k++) {
          if (src[row + k] != 0) {
            v = 1;
            break;
          }
        }
        tmp[row + x] = v;
      }
    }
    for (int x = 0; x < w; x++) {
      for (int y = 0; y < h; y++) {
        final int y0 = math.max(0, y - r);
        final int y1 = math.min(h - 1, y + r);
        int v = 0;
        for (int k = y0; k <= y1; k++) {
          if (tmp[k * w + x] != 0) {
            v = 1;
            break;
          }
        }
        dst[y * w + x] = v;
      }
    }
    return dst;
  }

  static Uint8List _erodeMask(Uint8List src, int w, int h, int r) {
    final Uint8List tmp = Uint8List(w * h);
    final Uint8List dst = Uint8List(w * h);
    for (int y = 0; y < h; y++) {
      final int row = y * w;
      for (int x = 0; x < w; x++) {
        final int x0 = math.max(0, x - r);
        final int x1 = math.min(w - 1, x + r);
        int v = 1;
        for (int k = x0; k <= x1; k++) {
          if (src[row + k] == 0) {
            v = 0;
            break;
          }
        }
        tmp[row + x] = v;
      }
    }
    for (int x = 0; x < w; x++) {
      for (int y = 0; y < h; y++) {
        final int y0 = math.max(0, y - r);
        final int y1 = math.min(h - 1, y + r);
        int v = 1;
        for (int k = y0; k <= y1; k++) {
          if (tmp[k * w + x] == 0) {
            v = 0;
            break;
          }
        }
        dst[y * w + x] = v;
      }
    }
    return dst;
  }

  // ---------------------------------------------------------------------------
  // 2. Flat-Buffer Perspective Homography Warp
  // ---------------------------------------------------------------------------

  static img.Image _perspectiveWarp(img.Image src, List<Offset> corners) {
    final double sw = src.width.toDouble();
    final double sh = src.height.toDouble();

    final p0 = Offset(corners[0].dx * sw, corners[0].dy * sh);
    final p1 = Offset(corners[1].dx * sw, corners[1].dy * sh);
    final p2 = Offset(corners[2].dx * sw, corners[2].dy * sh);
    final p3 = Offset(corners[3].dx * sw, corners[3].dy * sh);

    final double topW = (p1 - p0).distance;
    final double botW = (p2 - p3).distance;
    final double leftH = (p3 - p0).distance;
    final double rightH = (p2 - p1).distance;

    double targetW = math.max(topW, botW);
    double targetH = math.max(leftH, rightH);
    if (targetW < 10 || targetH < 10) return src;

    // Preserve true aspect ratio: keep at least 1200px on longest edge for crisp
    // dot-matrix rendering & OCR, while capping at 2000px.
    const double minOutEdge = 1200.0;
    const double maxOutEdge = 2000.0;
    final double maxDim = math.max(targetW, targetH);
    if (maxDim < minOutEdge) {
      final double scale = minOutEdge / maxDim;
      targetW *= scale;
      targetH *= scale;
    } else if (maxDim > maxOutEdge) {
      final double scale = maxOutEdge / maxDim;
      targetW *= scale;
      targetH *= scale;
    }

    final int outW = targetW.round().clamp(300, 2000);
    final int outH = targetH.round().clamp(300, 2000);

    final h = _computeHomography(
      dst: [
        const Offset(0, 0),
        Offset(outW - 1.0, 0),
        Offset(outW - 1.0, outH - 1.0),
        Offset(0, outH - 1.0),
      ],
      src: [p0, p1, p2, p3],
    );

    if (h == null) return src;

    final int srcW = src.width;
    final int srcH = src.height;
    final int maxSx = srcW - 1;
    final int maxSy = srcH - 1;
    final Uint8List srcRgb = src.getBytes(order: img.ChannelOrder.rgb);
    final Uint8List dstRgb = Uint8List(outW * outH * 3);

    final double h0 = h[0], h1 = h[1], h2 = h[2];
    final double h3 = h[3], h4 = h[4], h5 = h[5];
    final double h6 = h[6], h7 = h[7];

    int outPtr = 0;
    for (int y = 0; y < outH; y++) {
      final double hy1 = h1 * y + h2;
      final double hy4 = h4 * y + h5;
      final double hy7 = h7 * y + 1.0;

      for (int x = 0; x < outW; x++) {
        final double denom = h6 * x + hy7;
        if (denom.abs() < 1e-6) {
          outPtr += 3;
          continue;
        }
        final double sx = (h0 * x + hy1) / denom;
        final double sy = (h3 * x + hy4) / denom;

        final int ix = sx.floor().clamp(0, maxSx);
        final int iy = sy.floor().clamp(0, maxSy);
        final int ix1 = ix + 1 <= maxSx ? ix + 1 : maxSx;
        final int iy1 = iy + 1 <= maxSy ? iy + 1 : maxSy;
        final double fx = (sx - ix).clamp(0.0, 1.0);
        final double fy = (sy - iy).clamp(0.0, 1.0);
        final double ifx = 1.0 - fx;
        final double ify = 1.0 - fy;

        final double w00 = ifx * ify;
        final double w10 = fx * ify;
        final double w01 = ifx * fy;
        final double w11 = fx * fy;

        final int p00 = (iy * srcW + ix) * 3;
        final int p10 = (iy * srcW + ix1) * 3;
        final int p01 = (iy1 * srcW + ix) * 3;
        final int p11 = (iy1 * srcW + ix1) * 3;

        dstRgb[outPtr] = (srcRgb[p00] * w00 + srcRgb[p10] * w10 + srcRgb[p01] * w01 + srcRgb[p11] * w11)
            .round()
            .clamp(0, 255);
        dstRgb[outPtr + 1] = (srcRgb[p00 + 1] * w00 + srcRgb[p10 + 1] * w10 + srcRgb[p01 + 1] * w01 + srcRgb[p11 + 1] * w11)
            .round()
            .clamp(0, 255);
        dstRgb[outPtr + 2] = (srcRgb[p00 + 2] * w00 + srcRgb[p10 + 2] * w10 + srcRgb[p01 + 2] * w01 + srcRgb[p11 + 2] * w11)
            .round()
            .clamp(0, 255);
        outPtr += 3;
      }
    }

    return img.Image.fromBytes(
      width: outW,
      height: outH,
      bytes: dstRgb.buffer,
      numChannels: 3,
      order: img.ChannelOrder.rgb,
    );
  }

  /// Solves 8x8 linear system for planar homography mapping dst -> src.
  static List<double>? _computeHomography({
    required List<Offset> dst,
    required List<Offset> src,
  }) {
    final a = List.generate(8, (_) => List<double>.filled(9, 0.0));
    for (int i = 0; i < 4; i++) {
      final dx = dst[i].dx;
      final dy = dst[i].dy;
      final sx = src[i].dx;
      final sy = src[i].dy;

      a[2 * i] = [dx, dy, 1, 0, 0, 0, -dx * sx, -dy * sx, sx];
      a[2 * i + 1] = [0, 0, 0, dx, dy, 1, -dx * sy, -dy * sy, sy];
    }

    for (int col = 0; col < 8; col++) {
      int pivot = col;
      for (int row = col + 1; row < 8; row++) {
        if (a[row][col].abs() > a[pivot][col].abs()) pivot = row;
      }
      if (a[pivot][col].abs() < 1e-10) return null;
      final tmp = a[col];
      a[col] = a[pivot];
      a[pivot] = tmp;

      final div = a[col][col];
      for (int j = col; j < 9; j++) {
        a[col][j] /= div;
      }
      for (int row = 0; row < 8; row++) {
        if (row == col) continue;
        final factor = a[row][col];
        for (int j = col; j < 9; j++) {
          a[row][j] -= factor * a[col][j];
        }
      }
    }

    return List<double>.generate(8, (i) => a[i][8]);
  }

  // ---------------------------------------------------------------------------
  // 3. CamScanner-Grade Illumination Correction & Stroke-Aware Enhancement
  // ---------------------------------------------------------------------------

  static img.Image _applyScanFilter(img.Image warped, ScanFilterMode mode) {
    if (mode == ScanFilterMode.original) return warped;

    final int w = warped.width;
    final int h = warped.height;
    final int n = w * h;
    final Uint8List rgb = warped.getBytes(order: img.ChannelOrder.rgb);

    // Step A: Smooth local paper illumination map (shadow removal + white balance)
    const int bgLong = 128;
    final int bgW = w >= h ? bgLong : math.max(32, (bgLong * w / h).round());
    final int bgH = h >= w ? bgLong : math.max(32, (bgLong * h / w).round());
    final img.Image smallBg = img.copyResize(warped, width: bgW, height: bgH, interpolation: img.Interpolation.linear);
    Uint8List bgRgb = smallBg.getBytes(order: img.ChannelOrder.rgb);

    // Light 3x3 pre-smooth suppresses single-pixel glare spikes before max dilation
    bgRgb = _boxBlurRgb(bgRgb, bgW, bgH, 1);
    final int dilateR = math.max(3, (math.min(bgW, bgH) * 0.045).round());
    bgRgb = _dilateRgb(bgRgb, bgW, bgH, dilateR);
    bgRgb = _boxBlurRgb(bgRgb, bgW, bgH, dilateR);
    bgRgb = _boxBlurRgb(bgRgb, bgW, bgH, dilateR);

    // Step B: Normalize reflectance per pixel and compute lumN
    final Float32List rN = Float32List(n);
    final Float32List gN = Float32List(n);
    final Float32List bN = Float32List(n);
    final Float32List lumN = Float32List(n);

    final double scaleX = w > 1 ? (bgW - 1) / (w - 1) : 0.0;
    final double scaleY = h > 1 ? (bgH - 1) / (h - 1) : 0.0;

    for (int y = 0; y < h; y++) {
      final double gy = y * scaleY;
      final int iy0 = gy.floor().clamp(0, bgH - 1);
      final int iy1 = iy0 + 1 < bgH ? iy0 + 1 : bgH - 1;
      final double fy = gy - iy0;
      final double ify = 1.0 - fy;

      final int row = y * w;
      for (int x = 0; x < w; x++) {
        final double gx = x * scaleX;
        final int ix0 = gx.floor().clamp(0, bgW - 1);
        final int ix1 = ix0 + 1 < bgW ? ix0 + 1 : bgW - 1;
        final double fx = gx - ix0;
        final double ifx = 1.0 - fx;

        final double w00 = ifx * ify;
        final double w10 = fx * ify;
        final double w01 = ifx * fy;
        final double w11 = fx * fy;

        final int p00 = (iy0 * bgW + ix0) * 3;
        final int p10 = (iy0 * bgW + ix1) * 3;
        final int p01 = (iy1 * bgW + ix0) * 3;
        final int p11 = (iy1 * bgW + ix1) * 3;

        final double bgR = math.max(45.0, bgRgb[p00] * w00 + bgRgb[p10] * w10 + bgRgb[p01] * w01 + bgRgb[p11] * w11);
        final double bgG = math.max(45.0, bgRgb[p00 + 1] * w00 + bgRgb[p10 + 1] * w10 + bgRgb[p01 + 1] * w01 + bgRgb[p11 + 1] * w11);
        final double bgB = math.max(45.0, bgRgb[p00 + 2] * w00 + bgRgb[p10 + 2] * w10 + bgRgb[p01 + 2] * w01 + bgRgb[p11 + 2] * w11);

        final int i = row + x;
        final int ptr = i * 3;
        final double rn = (rgb[ptr] / bgR).clamp(0.0, 1.25);
        final double gn = (rgb[ptr + 1] / bgG).clamp(0.0, 1.25);
        final double bn = (rgb[ptr + 2] / bgB).clamp(0.0, 1.25);

        rN[i] = rn;
        gN[i] = gn;
        bN[i] = bn;
        lumN[i] = 0.299 * rn + 0.587 * gn + 0.114 * bn;
      }
    }

    // Step C: 2D Integral image of lumN for O(1) character-scale & stroke-scale local means
    final int iw = w + 1;
    final Float64List integral = Float64List(iw * (h + 1));
    for (int y = 0; y < h; y++) {
      double rowSum = 0.0;
      final int srcRow = y * w;
      final int intRow = (y + 1) * iw;
      final int prevRow = y * iw;
      for (int x = 0; x < w; x++) {
        rowSum += lumN[srcRow + x];
        integral[intRow + x + 1] = integral[prevRow + x + 1] + rowSum;
      }
    }

    final int detailR = math.max(4, (math.min(w, h) * 0.0085).round());

    final Uint8List outRgb = Uint8List(n * 3);

    for (int y = 0; y < h; y++) {
      final int ly0 = math.max(0, y - detailR);
      final int ly1 = math.min(h - 1, y + detailR) + 1;

      final int row = y * w;
      for (int x = 0; x < w; x++) {
        final int lx0 = math.max(0, x - detailR);
        final int lx1 = math.min(w - 1, x + detailR) + 1;

        final double localSum = integral[ly1 * iw + lx1] -
            integral[ly0 * iw + lx1] -
            integral[ly1 * iw + lx0] +
            integral[ly0 * iw + lx0];
        final double localMean = localSum / ((lx1 - lx0) * (ly1 - ly0));

        final int i = row + x;
        final double lum = lumN[i];
        final double dLocal = localMean - lum;

        final double rn = rN[i];
        final double gn = gN[i];
        final double bn = bN[i];
        final double chroma = math.max(rn, math.max(gn, bn)) - math.min(rn, math.min(gn, bn));

        int outR, outG, outB;

        if (mode == ScanFilterMode.bwCrisp) {
          double v = lum;
          if (dLocal > 0.015) v -= (dLocal - 0.015) * 1.05;
          v = v.clamp(0.0, 1.0);
          if (v >= 0.945) {
            outR = outG = outB = 255;
          } else {
            final double t = ((v - 0.38) / (0.945 - 0.38)).clamp(0.0, 1.0);
            final int val = (math.pow(t, 2.05) * 255.0).round().clamp(0, 255);
            outR = outG = outB = val;
          }
        } else if (mode == ScanFilterMode.lighten) {
          final double strokeBoost = dLocal > 0.020 ? (dLocal - 0.020) * 0.35 : 0.0;
          final double cr = ((rn - strokeBoost - 0.12) / 0.84).clamp(0.0, 1.0);
          final double cg = ((gn - strokeBoost - 0.12) / 0.84).clamp(0.0, 1.0);
          final double cb = ((bn - strokeBoost - 0.12) / 0.84).clamp(0.0, 1.0);
          outR = (math.pow(cr, 1.15) * 255.0).round().clamp(0, 255);
          outG = (math.pow(cg, 1.15) * 255.0).round().clamp(0, 255);
          outB = (math.pow(cb, 1.15) * 255.0).round().clamp(0, 255);
        } else {
          // ScanFilterMode.enhance (CamScanner "Enhance / Magic Color")
          double v = lum;
          if (dLocal > 0.015) v -= (dLocal - 0.015) * 0.80;
          v = v.clamp(0.0, 1.0);

          if (v >= 0.94 && chroma < 0.065) {
            outR = outG = outB = 255;
          } else {
            final double tNeutral = ((v - 0.30) / (0.94 - 0.30)).clamp(0.0, 1.0);
            final double valNeutral = math.pow(tNeutral, 1.72) * 255.0;

            if (chroma < 0.065) {
              final int gray = valNeutral.round().clamp(0, 255);
              outR = outG = outB = gray;
            } else {
              // Colored ink signature or rubber stamp: preserve vivid hue on pure white paper
              final double cw = ((chroma - 0.065) / 0.10).clamp(0.0, 1.0);
              final double gentleStroke = dLocal > 0.018 ? (dLocal - 0.018) * 0.45 : 0.0;

              double cr = ((rn - gentleStroke - 0.16) / (0.94 - 0.16)).clamp(0.0, 1.0);
              double cg = ((gn - gentleStroke - 0.16) / (0.94 - 0.16)).clamp(0.0, 1.0);
              double cb = ((bn - gentleStroke - 0.16) / (0.94 - 0.16)).clamp(0.0, 1.0);

              final double cMean = (cr + cg + cb) / 3.0;
              cr = (cMean + (cr - cMean) * 1.28).clamp(0.0, 1.0) * 255.0;
              cg = (cMean + (cg - cMean) * 1.28).clamp(0.0, 1.0) * 255.0;
              cb = (cMean + (cb - cMean) * 1.28).clamp(0.0, 1.0) * 255.0;

              outR = (valNeutral + (cr - valNeutral) * cw).round().clamp(0, 255);
              outG = (valNeutral + (cg - valNeutral) * cw).round().clamp(0, 255);
              outB = (valNeutral + (cb - valNeutral) * cw).round().clamp(0, 255);
            }
          }
        }

        final int outPtr = i * 3;
        outRgb[outPtr] = outR;
        outRgb[outPtr + 1] = outG;
        outRgb[outPtr + 2] = outB;
      }
    }

    return img.Image.fromBytes(
      width: w,
      height: h,
      bytes: outRgb.buffer,
      numChannels: 3,
      order: img.ChannelOrder.rgb,
    );
  }

  /// Gentle, non-bloating illumination cleanup tailored for OCR on bold dot-matrix text.
  static img.Image _applyOcrCleanFilter(img.Image src) {
    final int w = src.width;
    final int h = src.height;
    final int n = w * h;
    final Uint8List rgb = src.getBytes(order: img.ChannelOrder.rgb);

    const int bgLong = 96;
    final int bgW = w >= h ? bgLong : math.max(24, (bgLong * w / h).round());
    final int bgH = h >= w ? bgLong : math.max(24, (bgLong * h / w).round());
    final img.Image smallBg = img.copyResize(src, width: bgW, height: bgH, interpolation: img.Interpolation.linear);
    Uint8List bgRgb = smallBg.getBytes(order: img.ChannelOrder.rgb);

    bgRgb = _boxBlurRgb(bgRgb, bgW, bgH, 1);
    final int dilateR = math.max(3, (math.min(bgW, bgH) * 0.06).round());
    bgRgb = _dilateRgb(bgRgb, bgW, bgH, dilateR);
    bgRgb = _boxBlurRgb(bgRgb, bgW, bgH, dilateR);

    final Uint8List outRgb = Uint8List(n * 3);
    final double scaleX = w > 1 ? (bgW - 1) / (w - 1) : 0.0;
    final double scaleY = h > 1 ? (bgH - 1) / (h - 1) : 0.0;

    for (int y = 0; y < h; y++) {
      final double gy = y * scaleY;
      final int iy0 = gy.floor().clamp(0, bgH - 1);
      final int iy1 = iy0 + 1 < bgH ? iy0 + 1 : bgH - 1;
      final double fy = gy - iy0;
      final double ify = 1.0 - fy;

      final int row = y * w;
      for (int x = 0; x < w; x++) {
        final double gx = x * scaleX;
        final int ix0 = gx.floor().clamp(0, bgW - 1);
        final int ix1 = ix0 + 1 < bgW ? ix0 + 1 : bgW - 1;
        final double fx = gx - ix0;
        final double ifx = 1.0 - fx;

        final double w00 = ifx * ify;
        final double w10 = fx * ify;
        final double w01 = ifx * fy;
        final double w11 = fx * fy;

        final int p00 = (iy0 * bgW + ix0) * 3;
        final int p10 = (iy0 * bgW + ix1) * 3;
        final int p01 = (iy1 * bgW + ix0) * 3;
        final int p11 = (iy1 * bgW + ix1) * 3;

        final double bgR = math.max(45.0, bgRgb[p00] * w00 + bgRgb[p10] * w10 + bgRgb[p01] * w01 + bgRgb[p11] * w11);
        final double bgG = math.max(45.0, bgRgb[p00 + 1] * w00 + bgRgb[p10 + 1] * w10 + bgRgb[p01 + 1] * w01 + bgRgb[p11 + 1] * w11);
        final double bgB = math.max(45.0, bgRgb[p00 + 2] * w00 + bgRgb[p10 + 2] * w10 + bgRgb[p01 + 2] * w01 + bgRgb[p11 + 2] * w11);

        final int ptr = (row + x) * 3;
        final double rn = (rgb[ptr] / bgR).clamp(0.0, 1.25);
        final double gn = (rgb[ptr + 1] / bgG).clamp(0.0, 1.25);
        final double bn = (rgb[ptr + 2] / bgB).clamp(0.0, 1.25);
        final double lum = 0.299 * rn + 0.587 * gn + 0.114 * bn;

        final double t = ((lum - 0.16) / (0.92 - 0.16)).clamp(0.0, 1.0);
        final int val = t >= 1.0 ? 255 : (math.pow(t, 1.18) * 255.0).round().clamp(0, 255);
        outRgb[ptr] = outRgb[ptr + 1] = outRgb[ptr + 2] = val;
      }
    }

    return img.Image.fromBytes(
      width: w,
      height: h,
      bytes: outRgb.buffer,
      numChannels: 3,
      order: img.ChannelOrder.rgb,
    );
  }

  static Uint8List _dilateRgb(Uint8List src, int w, int h, int r) {
    final Uint8List tmp = Uint8List(w * h * 3);
    final Uint8List dst = Uint8List(w * h * 3);

    for (int y = 0; y < h; y++) {
      final int row = y * w;
      for (int x = 0; x < w; x++) {
        final int x0 = math.max(0, x - r);
        final int x1 = math.min(w - 1, x + r);
        int mr = 0, mg = 0, mb = 0;
        for (int k = x0; k <= x1; k++) {
          final int p = (row + k) * 3;
          if (src[p] > mr) mr = src[p];
          if (src[p + 1] > mg) mg = src[p + 1];
          if (src[p + 2] > mb) mb = src[p + 2];
        }
        final int out = (row + x) * 3;
        tmp[out] = mr;
        tmp[out + 1] = mg;
        tmp[out + 2] = mb;
      }
    }

    for (int x = 0; x < w; x++) {
      for (int y = 0; y < h; y++) {
        final int y0 = math.max(0, y - r);
        final int y1 = math.min(h - 1, y + r);
        int mr = 0, mg = 0, mb = 0;
        for (int k = y0; k <= y1; k++) {
          final int p = (k * w + x) * 3;
          if (tmp[p] > mr) mr = tmp[p];
          if (tmp[p + 1] > mg) mg = tmp[p + 1];
          if (tmp[p + 2] > mb) mb = tmp[p + 2];
        }
        final int out = (y * w + x) * 3;
        dst[out] = mr;
        dst[out + 1] = mg;
        dst[out + 2] = mb;
      }
    }
    return dst;
  }

  static Uint8List _boxBlurRgb(Uint8List src, int w, int h, int r) {
    final Uint8List tmp = Uint8List(w * h * 3);
    final Uint8List dst = Uint8List(w * h * 3);

    for (int y = 0; y < h; y++) {
      final int row = y * w;
      for (int x = 0; x < w; x++) {
        final int x0 = math.max(0, x - r);
        final int x1 = math.min(w - 1, x + r);
        final int cnt = x1 - x0 + 1;
        int sr = 0, sg = 0, sb = 0;
        for (int k = x0; k <= x1; k++) {
          final int p = (row + k) * 3;
          sr += src[p];
          sg += src[p + 1];
          sb += src[p + 2];
        }
        final int out = (row + x) * 3;
        tmp[out] = sr ~/ cnt;
        tmp[out + 1] = sg ~/ cnt;
        tmp[out + 2] = sb ~/ cnt;
      }
    }

    for (int x = 0; x < w; x++) {
      for (int y = 0; y < h; y++) {
        final int y0 = math.max(0, y - r);
        final int y1 = math.min(h - 1, y + r);
        final int cnt = y1 - y0 + 1;
        int sr = 0, sg = 0, sb = 0;
        for (int k = y0; k <= y1; k++) {
          final int p = (k * w + x) * 3;
          sr += tmp[p];
          sg += tmp[p + 1];
          sb += tmp[p + 2];
        }
        final int out = (y * w + x) * 3;
        dst[out] = sr ~/ cnt;
        dst[out + 1] = sg ~/ cnt;
        dst[out + 2] = sb ~/ cnt;
      }
    }
    return dst;
  }

  /// Generates a clean A4 PDF named after the invoice number.
  static Future<Uint8List> buildCleanPdf(
    List<Uint8List> pageImageBytes, {
    required String invoiceNo,
    String? author,
  }) async {
    final doc = pw.Document(
      title: invoiceNo,
      author: author ?? 'Jay Pharma',
    );
    for (final bytes in pageImageBytes) {
      final image = pw.MemoryImage(bytes);
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(10),
          build: (ctx) => pw.Center(
            child: pw.Image(image, fit: pw.BoxFit.contain),
          ),
        ),
      );
    }
    return doc.save();
  }
}

class _OtsuResult {
  final int threshold;
  final double bgMean;
  final double fgMean;

  const _OtsuResult(this.threshold, this.bgMean, this.fgMean);
}
