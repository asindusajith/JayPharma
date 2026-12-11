import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../services/document_processor_service.dart';

class DocumentCropResult {
  final List<Offset> corners;
  final int quarterTurns;

  const DocumentCropResult({
    required this.corners,
    required this.quarterTurns,
  });
}

class DocumentCropScreen extends StatefulWidget {
  final Uint8List rawBytes;
  final List<Offset>? initialCorners;
  final int initialQuarterTurns;
  final bool isSinhala;

  const DocumentCropScreen({
    super.key,
    required this.rawBytes,
    this.initialCorners,
    this.initialQuarterTurns = 0,
    this.isSinhala = false,
  });

  @override
  State<DocumentCropScreen> createState() => _DocumentCropScreenState();
}

class _DocumentCropScreenState extends State<DocumentCropScreen> {
  static const List<Offset> _fullFrameCorners = [
    Offset(0.0, 0.0),
    Offset(1.0, 0.0),
    Offset(1.0, 1.0),
    Offset(0.0, 1.0),
  ];

  Uint8List? _previewBytes;
  Size _imageSize = const Size(3, 4);
  List<Offset> _corners = List<Offset>.from(DocumentProcessorService.defaultCorners);
  List<Offset> _autoDetectedCorners = List<Offset>.from(DocumentProcessorService.defaultCorners);
  bool _isDetecting = true;
  bool _autoConfident = false;
  int _quarterTurns = 0;

  /// 0..3 = corner handles (TL, TR, BR, BL)
  /// 4..7 = edge midpoint handles (Top, Right, Bottom, Left)
  int? _activeHandleIndex;
  Offset? _lastDragNorm;

  @override
  void initState() {
    super.initState();
    _quarterTurns = ((widget.initialQuarterTurns % 4) + 4) % 4;
    _runDetection(useInitialCorners: widget.initialCorners != null);
  }

  Future<void> _runDetection({bool useInitialCorners = false, List<Offset>? preserveCorners}) async {
    setState(() => _isDetecting = true);
    final detected = await DocumentProcessorService.detectDocumentCorners(
      widget.rawBytes,
      quarterTurns: _quarterTurns,
    );
    if (!mounted) return;

    final Size imgSz = (detected.imageWidth > 0 && detected.imageHeight > 0)
        ? Size(detected.imageWidth.toDouble(), detected.imageHeight.toDouble())
        : const Size(3, 4);

    List<Offset> chosen;
    if (preserveCorners != null && preserveCorners.length == 4) {
      chosen = DocumentProcessorService.orderCorners(preserveCorners);
    } else if (useInitialCorners && widget.initialCorners != null && widget.initialCorners!.length == 4) {
      chosen = DocumentProcessorService.orderCorners(widget.initialCorners!);
    } else {
      chosen = List<Offset>.from(detected.corners);
    }

    setState(() {
      _previewBytes = detected.previewBytes;
      _imageSize = imgSz;
      _autoDetectedCorners = List<Offset>.from(detected.corners);
      _autoConfident = detected.confident;
      _corners = chosen;
      _isDetecting = false;
    });
  }

  Future<void> _rotate(int deltaTurns) async {
    if (_isDetecting) return;
    final int nextTurns = ((_quarterTurns + deltaTurns) % 4 + 4) % 4;
    final List<Offset> transformed = _corners.map((p) {
      if (deltaTurns % 4 == 1 || deltaTurns == -3) {
        // 90 deg clockwise: (x, y) -> (1 - y, x)
        return Offset((1.0 - p.dy).clamp(0.0, 1.0), p.dx.clamp(0.0, 1.0));
      } else {
        // 90 deg counter-clockwise: (x, y) -> (y, 1 - x)
        return Offset(p.dy.clamp(0.0, 1.0), (1.0 - p.dx).clamp(0.0, 1.0));
      }
    }).toList();

    _quarterTurns = nextTurns;
    await _runDetection(preserveCorners: transformed);
  }

  Rect _computeImageRect(Size viewport) {
    const double pad = 18.0;
    final Rect paddedBox = Rect.fromLTWH(
      pad,
      pad,
      (viewport.width - pad * 2).clamp(40.0, viewport.width),
      (viewport.height - pad * 2).clamp(40.0, viewport.height),
    );
    final FittedSizes fitted = applyBoxFit(BoxFit.contain, _imageSize, paddedBox.size);
    return Alignment.center.inscribe(fitted.destination, paddedBox);
  }

  Offset _normToScreen(Offset norm, Rect imageRect) {
    return Offset(
      imageRect.left + norm.dx * imageRect.width,
      imageRect.top + norm.dy * imageRect.height,
    );
  }

  Offset _screenToNorm(Offset pos, Rect imageRect) {
    final nx = ((pos.dx - imageRect.left) / imageRect.width).clamp(0.0, 1.0);
    final ny = ((pos.dy - imageRect.top) / imageRect.height).clamp(0.0, 1.0);
    return Offset(nx, ny);
  }

  bool _remainsConvexAndValid(List<Offset> q) {
    int? sign;
    for (int i = 0; i < 4; i++) {
      final a = q[i];
      final b = q[(i + 1) % 4];
      final c = q[(i + 2) % 4];
      final cross = (b.dx - a.dx) * (c.dy - b.dy) - (b.dy - a.dy) * (c.dx - b.dx);
      if (cross.abs() < 1e-4) return false;
      final cur = cross > 0 ? 1 : -1;
      sign ??= cur;
      if (sign != cur) return false;
      if ((b - a).distance < 0.08) return false;
    }
    return true;
  }

  void _onPanStart(DragStartDetails details, Rect imageRect) {
    if (_isDetecting) return;
    final pos = details.localPosition;
    int? bestIdx;
    double bestDist = 36.0;

    // Prioritize 4 corner handles
    for (int i = 0; i < 4; i++) {
      final pt = _normToScreen(_corners[i], imageRect);
      final d = (pt - pos).distance;
      if (d < bestDist) {
        bestDist = d;
        bestIdx = i;
      }
    }

    // Check 4 edge midpoint handles if no corner was hit
    if (bestIdx == null) {
      bestDist = 30.0;
      for (int e = 0; e < 4; e++) {
        final a = _normToScreen(_corners[e], imageRect);
        final b = _normToScreen(_corners[(e + 1) % 4], imageRect);
        final mid = Offset((a.dx + b.dx) * 0.5, (a.dy + b.dy) * 0.5);
        final d = (mid - pos).distance;
        if (d < bestDist) {
          bestDist = d;
          bestIdx = 4 + e;
        }
      }
    }

    setState(() {
      _activeHandleIndex = bestIdx;
      _lastDragNorm = _screenToNorm(pos, imageRect);
    });
  }

  void _onPanUpdate(DragUpdateDetails details, Rect imageRect) {
    final idx = _activeHandleIndex;
    if (idx == null || _isDetecting) return;

    final normPos = _screenToNorm(details.localPosition, imageRect);

    if (idx < 4) {
      final candidate = List<Offset>.from(_corners);
      candidate[idx] = normPos;
      if (_remainsConvexAndValid(candidate)) {
        setState(() {
          _corners = candidate;
          _lastDragNorm = normPos;
        });
      }
    } else {
      final prevNorm = _lastDragNorm ?? normPos;
      final delta = normPos - prevNorm;
      final int e = idx - 4;
      final int i0 = e;
      final int i1 = (e + 1) % 4;
      final candidate = List<Offset>.from(_corners);
      candidate[i0] = Offset(
        (candidate[i0].dx + delta.dx).clamp(0.0, 1.0),
        (candidate[i0].dy + delta.dy).clamp(0.0, 1.0),
      );
      candidate[i1] = Offset(
        (candidate[i1].dx + delta.dx).clamp(0.0, 1.0),
        (candidate[i1].dy + delta.dy).clamp(0.0, 1.0),
      );
      if (_remainsConvexAndValid(candidate)) {
        setState(() {
          _corners = candidate;
          _lastDragNorm = normPos;
        });
      } else {
        _lastDragNorm = normPos;
      }
    }
  }

  void _onPanEnd(_) {
    setState(() {
      _activeHandleIndex = null;
      _lastDragNorm = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isSi = widget.isSinhala;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isSi ? 'දාර සකසන්න' : 'Crop & Align',
              style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
            ),
            Text(
              _isDetecting
                  ? (isSi ? 'ලේඛනයේ දාර හඳුනා ගනිමින්...' : 'Detecting paper edges...')
                  : (_autoConfident
                      ? (isSi ? 'ස්වයංක්‍රීයව දාර හඳුනා ගන්නා ලදී' : 'Paper edges auto-detected')
                      : (isSi ? 'දාර අතින් සකසන්න' : 'Adjust corners to paper edges')),
              style: GoogleFonts.inter(fontSize: 10.5, color: const Color(0xFF94A3B8)),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _isDetecting
                ? null
                : () => setState(() => _corners = List<Offset>.from(_autoDetectedCorners)),
            child: Text(
              'Auto',
              style: TextStyle(
                color: _isDetecting ? Colors.white38 : const Color(0xFF10B981),
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          TextButton(
            onPressed: _isDetecting
                ? null
                : () => setState(() => _corners = List<Offset>.from(_fullFrameCorners)),
            child: Text(
              'All',
              style: TextStyle(
                color: _isDetecting ? Colors.white38 : Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final viewport = Size(constraints.maxWidth, constraints.maxHeight);
                final imageRect = _computeImageRect(viewport);
                final activeCorner = (_activeHandleIndex != null && _activeHandleIndex! < 4)
                    ? _corners[_activeHandleIndex!]
                    : null;

                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (d) => _onPanStart(d, imageRect),
                  onPanUpdate: (d) => _onPanUpdate(d, imageRect),
                  onPanEnd: _onPanEnd,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (_previewBytes != null)
                        Positioned.fromRect(
                          rect: imageRect,
                          child: Image.memory(
                            _previewBytes!,
                            fit: BoxFit.fill,
                            gaplessPlayback: true,
                          ),
                        ),
                      if (_previewBytes != null && !_isDetecting)
                        CustomPaint(
                          painter: _DocumentCropOverlayPainter(
                            corners: _corners,
                            imageRect: imageRect,
                            showGrid: _activeHandleIndex != null,
                            activeHandleIndex: _activeHandleIndex,
                          ),
                        ),
                      if (_previewBytes != null && activeCorner != null && !_isDetecting)
                        _buildMagnifierLoupe(
                          activeCorner: activeCorner,
                          imageRect: imageRect,
                          viewport: viewport,
                        ),
                      if (_isDetecting)
                        Container(
                          color: Colors.black54,
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0F172A),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: Colors.white24),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.4,
                                      color: Color(0xFF10B981),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Text(
                                    isSi ? 'දාර සොයමින්...' : 'Detecting paper edges...',
                                    style: GoogleFonts.inter(color: Colors.white, fontSize: 12.5),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Container(
              color: const Color(0xFF0F172A),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton.icon(
                    onPressed: _isDetecting ? null : () => _rotate(3),
                    icon: const Icon(Icons.rotate_left, color: Colors.white),
                    label: Text(isSi ? 'වම' : 'Left', style: const TextStyle(color: Colors.white)),
                  ),
                  TextButton.icon(
                    onPressed: _isDetecting ? null : () => _rotate(1),
                    icon: const Icon(Icons.rotate_right, color: Colors.white),
                    label: Text(isSi ? 'දකුණ' : 'Right', style: const TextStyle(color: Colors.white)),
                  ),
                  ElevatedButton.icon(
                    onPressed: _isDetecting
                        ? null
                        : () => Navigator.pop(
                              context,
                              DocumentCropResult(
                                corners: _corners,
                                quarterTurns: _quarterTurns,
                              ),
                            ),
                    icon: const Icon(Icons.arrow_forward_rounded),
                    label: Text(
                      isSi ? 'ඊළඟ' : 'Next',
                      style: GoogleFonts.inter(fontWeight: FontWeight.bold),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF10B981),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMagnifierLoupe({
    required Offset activeCorner,
    required Rect imageRect,
    required Size viewport,
  }) {
    const double loupeSize = 112.0;
    const double zoom = 2.4;
    final bool placeRight = activeCorner.dx < 0.35 && activeCorner.dy < 0.35;

    return Positioned(
      top: 14,
      left: placeRight ? null : 14,
      right: placeRight ? 14 : null,
      child: IgnorePointer(
        child: Container(
          width: loupeSize,
          height: loupeSize,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.black,
            border: Border.all(color: const Color(0xFF10B981), width: 2.5),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.55),
                blurRadius: 10,
                spreadRadius: 2,
              ),
            ],
          ),
          child: ClipOval(
            child: Stack(
              children: [
                Positioned(
                  left: (loupeSize * 0.5) - activeCorner.dx * imageRect.width * zoom,
                  top: (loupeSize * 0.5) - activeCorner.dy * imageRect.height * zoom,
                  width: imageRect.width * zoom,
                  height: imageRect.height * zoom,
                  child: Image.memory(
                    _previewBytes!,
                    fit: BoxFit.fill,
                    gaplessPlayback: true,
                  ),
                ),
                // Crosshair
                Center(
                  child: Container(
                    width: 22,
                    height: 1.5,
                    color: const Color(0xFF10B981),
                  ),
                ),
                Center(
                  child: Container(
                    width: 1.5,
                    height: 22,
                    color: const Color(0xFF10B981),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DocumentCropOverlayPainter extends CustomPainter {
  final List<Offset> corners;
  final Rect imageRect;
  final bool showGrid;
  final int? activeHandleIndex;

  const _DocumentCropOverlayPainter({
    required this.corners,
    required this.imageRect,
    required this.showGrid,
    required this.activeHandleIndex,
  });

  Offset _toScreen(Offset norm) => Offset(
        imageRect.left + norm.dx * imageRect.width,
        imageRect.top + norm.dy * imageRect.height,
      );

  @override
  void paint(Canvas canvas, Size size) {
    final pts = corners.map(_toScreen).toList();

    final quadPath = Path()
      ..moveTo(pts[0].dx, pts[0].dy)
      ..lineTo(pts[1].dx, pts[1].dy)
      ..lineTo(pts[2].dx, pts[2].dy)
      ..lineTo(pts[3].dx, pts[3].dy)
      ..close();

    // Dim everything outside the quad
    final maskPath = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addPath(quadPath, Offset.zero);
    canvas.drawPath(
      maskPath,
      Paint()..color = Colors.black.withValues(alpha: 0.52),
    );

    // Alignment 3x3 grid lines inside quad when dragging
    if (showGrid) {
      final gridPaint = Paint()
        ..color = const Color(0xFF10B981).withValues(alpha: 0.45)
        ..strokeWidth = 1.0;
      for (int i = 1; i <= 2; i++) {
        final double t = i / 3.0;
        final top = Offset.lerp(pts[0], pts[1], t)!;
        final bot = Offset.lerp(pts[3], pts[2], t)!;
        canvas.drawLine(top, bot, gridPaint);

        final left = Offset.lerp(pts[0], pts[3], t)!;
        final right = Offset.lerp(pts[1], pts[2], t)!;
        canvas.drawLine(left, right, gridPaint);
      }
    }

    // Quad outline
    final linePaint = Paint()
      ..color = const Color(0xFF10B981)
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;
    canvas.drawPath(quadPath, linePaint);

    final handleFill = Paint()..color = const Color(0xFF10B981);
    final activeFill = Paint()..color = const Color(0xFF38BDF8);
    final borderPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 2.2
      ..style = PaintingStyle.stroke;

    // 4 Edge midpoint capsule handles
    for (int e = 0; e < 4; e++) {
      final a = pts[e];
      final b = pts[(e + 1) % 4];
      final mid = Offset((a.dx + b.dx) * 0.5, (a.dy + b.dy) * 0.5);
      final angle = (b - a).direction;
      final isActive = activeHandleIndex == 4 + e;

      canvas.save();
      canvas.translate(mid.dx, mid.dy);
      canvas.rotate(angle);
      final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: 22, height: 8),
        const Radius.circular(4),
      );
      canvas.drawRRect(rect, isActive ? activeFill : handleFill);
      canvas.drawRRect(rect, borderPaint);
      canvas.restore();
    }

    // 4 Corner circular handles
    for (int i = 0; i < 4; i++) {
      final isActive = activeHandleIndex == i;
      final double r = isActive ? 12.5 : 10.0;
      canvas.drawCircle(pts[i], r, isActive ? activeFill : handleFill);
      canvas.drawCircle(pts[i], r, borderPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _DocumentCropOverlayPainter oldDelegate) => true;
}
