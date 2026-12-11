import 'dart:convert';
import 'dart:typed_data';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../../models/delivery_models.dart';
import '../../providers/app_state.dart';
import '../../services/delivery_offline_queue.dart';
import '../../services/document_processor_service.dart';
import '../../services/ocr_matcher.dart';
import '../../services/ocr_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/document_crop_screen.dart';

class _ScannedPage {
  final Uint8List rawBytes;
  final List<Offset> corners;
  final int quarterTurns;
  final Uint8List warpedOriginalBytes;
  final Uint8List cleanedBytes;

  const _ScannedPage({
    required this.rawBytes,
    required this.corners,
    required this.quarterTurns,
    required this.warpedOriginalBytes,
    required this.cleanedBytes,
  });

  _ScannedPage copyWith({
    List<Offset>? corners,
    int? quarterTurns,
    Uint8List? warpedOriginalBytes,
    Uint8List? cleanedBytes,
  }) {
    return _ScannedPage(
      rawBytes: rawBytes,
      corners: corners ?? this.corners,
      quarterTurns: quarterTurns ?? this.quarterTurns,
      warpedOriginalBytes: warpedOriginalBytes ?? this.warpedOriginalBytes,
      cleanedBytes: cleanedBytes ?? this.cleanedBytes,
    );
  }
}

class DeliveryInvoiceScanScreen extends StatefulWidget {
  final DeliveryAssignment assignment;

  const DeliveryInvoiceScanScreen({super.key, required this.assignment});

  @override
  State<DeliveryInvoiceScanScreen> createState() => _DeliveryInvoiceScanScreenState();
}

class _DeliveryInvoiceScanScreenState extends State<DeliveryInvoiceScanScreen> {
  CameraController? _cameraController;
  bool _isCameraInit = true;
  String? _cameraError;
  FlashMode _flashMode = FlashMode.off;
  bool _showCameraView = true;
  bool _isCapturing = false;
  bool _isProcessing = false;
  bool _isUploading = false;
  ScanFilterMode _filterMode = ScanFilterMode.enhance;
  Offset? _focusPointNorm;

  final List<_ScannedPage> _pages = [];
  OcrVerificationResult? _ocrResult;

  @override
  void initState() {
    super.initState();
    _initCamera();
  }

  Future<void> _initCamera() async {
    setState(() {
      _isCameraInit = true;
      _cameraError = null;
    });
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) {
        if (mounted) {
          setState(() {
            _isCameraInit = false;
            _cameraError = 'No camera detected on this device.';
          });
        }
        return;
      }
      final backCam = cams.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cams.first,
      );

      CameraController ctrl = CameraController(
        backCam,
        ResolutionPreset.veryHigh,
        enableAudio: false,
      );
      try {
        await ctrl.initialize();
      } catch (_) {
        await ctrl.dispose();
        ctrl = CameraController(
          backCam,
          ResolutionPreset.high,
          enableAudio: false,
        );
        await ctrl.initialize();
      }

      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      setState(() {
        _cameraController = ctrl;
        _isCameraInit = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _isCameraInit = false;
          _cameraError = 'Camera unavailable: $e';
        });
      }
    }
  }

  @override
  void dispose() {
    _cameraController?.dispose();
    super.dispose();
  }

  Future<void> _handleTapToFocus(TapUpDetails details, BoxConstraints constraints) async {
    final ctrl = _cameraController;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    final nx = (details.localPosition.dx / constraints.maxWidth).clamp(0.05, 0.95);
    final ny = (details.localPosition.dy / constraints.maxHeight).clamp(0.05, 0.95);
    setState(() => _focusPointNorm = Offset(nx, ny));
    try {
      await ctrl.setFocusPoint(Offset(nx, ny));
      await ctrl.setExposurePoint(Offset(nx, ny));
    } catch (_) {}
    Future.delayed(const Duration(milliseconds: 950), () {
      if (mounted) setState(() => _focusPointNorm = null);
    });
  }

  Future<void> _processAndVerifyPage(
    Uint8List rawBytes, {
    required List<Offset> corners,
    required int quarterTurns,
    int replaceIdx = -1,
  }) async {
    setState(() {
      _isProcessing = true;
      _showCameraView = false;
    });

    try {
      final processed = await DocumentProcessorService.processScannedPage(
        rawBytes,
        customCorners: corners,
        quarterTurns: quarterTurns,
        filterMode: _filterMode,
      );

      if (!mounted) return;
      final page = _ScannedPage(
        rawBytes: rawBytes,
        corners: processed.detectedCorners,
        quarterTurns: quarterTurns,
        warpedOriginalBytes: processed.warpedOriginalBytes,
        cleanedBytes: processed.cleanedImageBytes,
      );

      setState(() {
        if (replaceIdx >= 0 && replaceIdx < _pages.length) {
          _pages[replaceIdx] = page;
        } else {
          _pages.add(page);
        }
      });

      await _runOcrVerification();
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _applyFilterModeToAllPages(ScanFilterMode mode) async {
    if (_isProcessing) return;
    setState(() {
      _filterMode = mode;
      _isProcessing = true;
    });
    try {
      final updated = <_ScannedPage>[];
      for (final page in _pages) {
        final cleaned = await DocumentProcessorService.applyFilterToWarped(
          page.warpedOriginalBytes,
          filterMode: mode,
        );
        updated.add(page.copyWith(cleanedBytes: cleaned));
      }
      if (!mounted) return;
      setState(() {
        _pages
          ..clear()
          ..addAll(updated);
      });
      await _runOcrVerification();
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _recropPage(int index) async {
    if (_isProcessing || index < 0 || index >= _pages.length) return;
    final appState = Provider.of<AppState>(context, listen: false);
    final isSi = appState.currentLanguage == 'si';
    final page = _pages[index];

    final cropResult = await Navigator.push<DocumentCropResult>(
      context,
      MaterialPageRoute(
        builder: (_) => DocumentCropScreen(
          rawBytes: page.rawBytes,
          initialCorners: page.corners,
          initialQuarterTurns: page.quarterTurns,
          isSinhala: isSi,
        ),
      ),
    );
    if (cropResult != null && mounted) {
      await _processAndVerifyPage(
        page.rawBytes,
        corners: cropResult.corners,
        quarterTurns: cropResult.quarterTurns,
        replaceIdx: index,
      );
    }
  }

  Future<void> _rotatePage(int index) async {
    if (_isProcessing || index < 0 || index >= _pages.length) return;
    final page = _pages[index];
    final nextTurns = (page.quarterTurns + 1) % 4;
    final rotatedCorners = DocumentProcessorService.orderCorners(
      page.corners
          .map((p) => Offset((1.0 - p.dy).clamp(0.0, 1.0), p.dx.clamp(0.0, 1.0)))
          .toList(),
    );
    await _processAndVerifyPage(
      page.rawBytes,
      corners: rotatedCorners,
      quarterTurns: nextTurns,
      replaceIdx: index,
    );
  }

  Future<void> _runOcrVerification() async {
    if (_pages.isEmpty) return;

    // Pass 1: Use enhanced image (or internal enhance copy if user chose original/lighten)
    OcrVerificationResult? bestResult = await _ocrAcrossPages(
      useBwCrisp: false,
    );

    // Pass 2 fallback: if low confidence, retry with high-contrast B&W crisp filter
    if (bestResult != null && bestResult.status == OcrMatchStatus.lowConfidence) {
      final pass2 = await _ocrAcrossPages(useBwCrisp: true);
      if (pass2 != null && (pass2.isMatched || pass2.status == OcrMatchStatus.mismatch)) {
        bestResult = pass2;
      }
    }

    if (mounted) {
      setState(() => _ocrResult = bestResult);
    }
  }

  Future<OcrVerificationResult?> _ocrAcrossPages({required bool useBwCrisp}) async {
    OcrVerificationResult? bestResult;
    final combinedText = StringBuffer();

    for (final page in _pages) {
      final Uint8List ocrBytes;
      if (useBwCrisp) {
        ocrBytes = await DocumentProcessorService.applyFilterToWarped(
          page.warpedOriginalBytes,
          filterMode: ScanFilterMode.bwCrisp,
        );
      } else if (_filterMode == ScanFilterMode.original || _filterMode == ScanFilterMode.lighten) {
        ocrBytes = await DocumentProcessorService.applyFilterToWarped(
          page.warpedOriginalBytes,
          filterMode: ScanFilterMode.enhance,
        );
      } else {
        ocrBytes = page.cleanedBytes;
      }

      final res = await OcrService.verifyInvoiceFromImage(
        imageBytes: ocrBytes,
        targetInvoiceNo: widget.assignment.invoiceNo,
      );
      combinedText.writeln(res.fullText);
      if (res.isMatched) {
        return res;
      }
      bestResult ??= res;
    }

    if (bestResult != null && !bestResult.isMatched && _pages.length > 1) {
      bestResult = OcrInvoiceMatcher.verify(
        targetInvoiceNo: widget.assignment.invoiceNo,
        rawOcrText: combinedText.toString(),
      );
    }
    return bestResult;
  }

  Future<void> _capturePhoto() async {
    if (_cameraController == null || !_cameraController!.value.isInitialized || _isCapturing) return;
    final isSi = Provider.of<AppState>(context, listen: false).currentLanguage == 'si';
    setState(() => _isCapturing = true);
    try {
      final file = await _cameraController!.takePicture();
      final bytes = await file.readAsBytes();
      if (mounted) {
        final cropResult = await Navigator.push<DocumentCropResult>(
          context,
          MaterialPageRoute(
            builder: (_) => DocumentCropScreen(rawBytes: bytes, isSinhala: isSi),
          ),
        );
        if (cropResult != null && mounted) {
          await _processAndVerifyPage(
            bytes,
            corners: cropResult.corners,
            quarterTurns: cropResult.quarterTurns,
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Capture failed: $e'), backgroundColor: AppTheme.dangerRed),
        );
      }
    } finally {
      if (mounted) setState(() => _isCapturing = false);
    }
  }

  Future<void> _pickImageFallback() async {
    final isSi = Provider.of<AppState>(context, listen: false).currentLanguage == 'si';
    try {
      final picker = ImagePicker();
      final file = await picker.pickImage(source: ImageSource.gallery, imageQuality: 96);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (mounted) {
        final cropResult = await Navigator.push<DocumentCropResult>(
          context,
          MaterialPageRoute(
            builder: (_) => DocumentCropScreen(rawBytes: bytes, isSinhala: isSi),
          ),
        );
        if (cropResult != null && mounted) {
          await _processAndVerifyPage(
            bytes,
            corners: cropResult.corners,
            quarterTurns: cropResult.quarterTurns,
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('File pick failed: $e'), backgroundColor: AppTheme.dangerRed),
        );
      }
    }
  }

  Future<void> _toggleFlash() async {
    if (_cameraController == null || !_cameraController!.value.isInitialized) return;
    try {
      final next = _flashMode == FlashMode.off ? FlashMode.torch : FlashMode.off;
      await _cameraController!.setFlashMode(next);
      setState(() => _flashMode = next);
    } catch (_) {}
  }

  void _openFullScreenPreview(Uint8List imageBytes, int pageNum) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: Text('Page $pageNum', style: GoogleFonts.outfit(fontSize: 16)),
          ),
          body: InteractiveViewer(
            minScale: 1.0,
            maxScale: 5.0,
            child: Center(
              child: Image.memory(imageBytes, fit: BoxFit.contain),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _submitScan({required String verificationMode}) async {
    if (_pages.isEmpty || _isUploading) return;
    final appState = Provider.of<AppState>(context, listen: false);
    final isSi = appState.currentLanguage == 'si';

    setState(() => _isUploading = true);
    try {
      final pdfBytes = await DocumentProcessorService.buildCleanPdf(
        _pages.map((p) => p.cleanedBytes).toList(),
        invoiceNo: widget.assignment.invoiceNo,
        author: appState.collectorName,
      );
      final pdfBase64 = base64Encode(pdfBytes);

      try {
        final response = await http
            .post(
              Uri.parse('${appState.apiBaseUrl}/delivery/assignments/${widget.assignment.id}/upload-scan'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'fileBase64': pdfBase64,
                'ocrDetectedInvoiceNo': _ocrResult?.detectedInvoiceNo ?? widget.assignment.invoiceNo,
                'ocrFullText': _ocrResult?.fullText ?? '',
                'verificationMode': verificationMode,
                'collectorId': appState.collectorId,
              }),
            )
            .timeout(const Duration(seconds: 40));

        final body = jsonDecode(response.body);
        if (response.statusCode == 200 && body['success'] == true) {
          if (mounted) {
            Navigator.pop(context, body['message']?.toString() ?? 'Uploaded successfully!');
          }
          return;
        }

        if (response.statusCode == 400 || response.statusCode == 409) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(body['error']?.toString() ?? 'Upload rejected.'),
                backgroundColor: AppTheme.dangerRed,
                duration: const Duration(seconds: 5),
              ),
            );
          }
          return;
        }
        throw Exception('Server status ${response.statusCode}');
      } catch (networkErr) {
        await DeliveryOfflineQueueService.enqueueScan(
          QueuedDeliveryScan(
            assignmentId: widget.assignment.id,
            invoiceNo: widget.assignment.invoiceNo,
            customerName: widget.assignment.customerName,
            collectorId: appState.collectorId,
            ocrDetectedInvoiceNo: _ocrResult?.detectedInvoiceNo,
            ocrFullText: _ocrResult?.fullText ?? '',
            verificationMode: verificationMode,
            pdfBase64: pdfBase64,
            queuedAt: DateTime.now(),
          ),
        );
        if (mounted) {
          Navigator.pop(
            context,
            isSi
                ? 'අන්තර්ජාලය නොමැති බැවින් Scan පිටපත ආරක්ෂිතව උපාංගයේ සුරැකිණි. සම්බන්ධතාවය ලැබුණු වහාම Upload වනු ඇත.'
                : 'No internet connection. Scan saved securely offline and will auto-upload when connectivity returns.',
          );
        }
      }
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  String _filterLabel(ScanFilterMode mode, bool isSi) {
    switch (mode) {
      case ScanFilterMode.enhance:
        return isSi ? 'පැහැදිලි (Auto)' : 'Enhance';
      case ScanFilterMode.bwCrisp:
        return isSi ? 'කළු-සුදු (Crisp)' : 'B&W Crisp';
      case ScanFilterMode.lighten:
        return isSi ? 'සැහැල්ලු (Lighten)' : 'Lighten';
      case ScanFilterMode.original:
        return isSi ? 'මුල් පිටපත' : 'Original';
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final isSi = appState.currentLanguage == 'si';
    final a = widget.assignment;

    if (_showCameraView) {
      return Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isSi ? 'අත්සන් කළ ඉන්වොයිසිය Scan කරන්න' : 'Scan Signed Invoice',
                style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
              ),
              Text(
                'Invoice #${a.invoiceNo} • ${a.customerName}',
                style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFF94A3B8)),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          actions: [
            if (_cameraController != null && _cameraController!.value.isInitialized)
              IconButton(
                icon: Icon(_flashMode == FlashMode.off ? Icons.flash_off : Icons.flash_on, color: Colors.amber),
                onPressed: _toggleFlash,
              ),
            if (_pages.isNotEmpty)
              TextButton(
                onPressed: () => setState(() => _showCameraView = false),
                child: Text(
                  'Preview (${_pages.length})',
                  style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold),
                ),
              ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: _isCameraInit
                    ? const Center(child: CircularProgressIndicator(color: Colors.white))
                    : (_cameraError != null || _cameraController == null || !_cameraController!.value.isInitialized)
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(Icons.videocam_off_rounded, size: 54, color: Color(0xFF94A3B8)),
                                  const SizedBox(height: 12),
                                  Text(
                                    _cameraError ?? 'Camera unavailable.',
                                    textAlign: TextAlign.center,
                                    style: GoogleFonts.inter(color: Colors.white70, fontSize: 13),
                                  ),
                                  const SizedBox(height: 20),
                                  ElevatedButton.icon(
                                    icon: const Icon(Icons.photo_library_rounded),
                                    label: Text(isSi ? 'Scan ඡායාරූපයක් තෝරන්න' : 'Select Scan Photo'),
                                    onPressed: _pickImageFallback,
                                  ),
                                ],
                              ),
                            ),
                          )
                        : LayoutBuilder(
                            builder: (context, constraints) {
                              return GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTapUp: (d) => _handleTapToFocus(d, constraints),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Center(child: CameraPreview(_cameraController!)),
                                    IgnorePointer(
                                      child: CustomPaint(
                                        painter: const _ViewfinderBracketsPainter(),
                                      ),
                                    ),
                                    Positioned(
                                      top: 14,
                                      left: 0,
                                      right: 0,
                                      child: Center(
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                                          decoration: BoxDecoration(
                                            color: Colors.black54,
                                            borderRadius: BorderRadius.circular(20),
                                          ),
                                          child: Text(
                                            isSi
                                                ? 'මුළු ඉන්වොයිස් පිටුවම රාමුව තුළ පැහැදිලිව තබන්න'
                                                : 'Keep the entire invoice inside frame • Tap to focus',
                                            style: GoogleFonts.inter(fontSize: 11.5, color: Colors.white),
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (_focusPointNorm != null)
                                      Positioned(
                                        left: _focusPointNorm!.dx * constraints.maxWidth - 26,
                                        top: _focusPointNorm!.dy * constraints.maxHeight - 26,
                                        child: IgnorePointer(
                                          child: Container(
                                            width: 52,
                                            height: 52,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              border: Border.all(color: const Color(0xFF10B981), width: 2),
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
              Container(
                color: const Color(0xFF0F172A),
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.photo_library_outlined, color: Colors.white70, size: 26),
                      tooltip: isSi ? 'ගැලරියෙන් තෝරන්න' : 'Choose Image',
                      onPressed: _pickImageFallback,
                    ),
                    GestureDetector(
                      onTap: (_isCapturing || _cameraController == null || !_cameraController!.value.isInitialized)
                          ? null
                          : _capturePhoto,
                      child: Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 4),
                          color: _isCapturing ? Colors.grey : const Color(0xFF10B981),
                        ),
                        child: _isCapturing
                            ? const Padding(
                                padding: EdgeInsets.all(20),
                                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 3),
                              )
                            : const Icon(Icons.document_scanner_rounded, color: Colors.white, size: 32),
                      ),
                    ),
                    const SizedBox(width: 48),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    final ocr = _ocrResult;
    final bool canDirectSubmit = ocr != null && ocr.isMatched && !_isProcessing && !_isUploading;
    final bool isMismatch = ocr != null && ocr.status == OcrMatchStatus.mismatch;
    final bool isLowConfidence = ocr != null && ocr.status == OcrMatchStatus.lowConfidence;

    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      appBar: AppBar(
        title: Text(
          isSi ? 'Scan පරීක්ෂාව & ඉදිරිපත් කිරීම' : 'Preview & OCR Verification',
          style: GoogleFonts.outfit(fontSize: 17, fontWeight: FontWeight.bold),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Selected Invoice Summary Banner
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Invoice #${a.invoiceNo}',
                              style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.primaryNavy),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEFF6FF),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '${a.invoiceNo}.pdf',
                                style: GoogleFonts.jetBrainsMono(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.primaryBlue),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${a.customerName}${a.town.isNotEmpty ? ' • ${a.town}' : ''}',
                          style: GoogleFonts.inter(fontSize: 12.5, color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // CamScanner-Style Filter Strip
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              isSi ? 'Scan පැහැදිලි කිරීමේ මාදිලිය' : 'Scan Filter Mode',
                              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                            ),
                            Text(
                              isSi ? 'අත්සන් සහ මුද්‍රා සුරකී' : 'Preserves signatures & stamps',
                              style: GoogleFonts.inter(fontSize: 10.5, color: AppTheme.textMuted),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            _buildFilterChip(
                              mode: ScanFilterMode.enhance,
                              icon: Icons.auto_fix_high_rounded,
                              label: _filterLabel(ScanFilterMode.enhance, isSi),
                            ),
                            const SizedBox(width: 6),
                            _buildFilterChip(
                              mode: ScanFilterMode.bwCrisp,
                              icon: Icons.contrast_rounded,
                              label: _filterLabel(ScanFilterMode.bwCrisp, isSi),
                            ),
                            const SizedBox(width: 6),
                            _buildFilterChip(
                              mode: ScanFilterMode.lighten,
                              icon: Icons.wb_sunny_outlined,
                              label: _filterLabel(ScanFilterMode.lighten, isSi),
                            ),
                            const SizedBox(width: 6),
                            _buildFilterChip(
                              mode: ScanFilterMode.original,
                              icon: Icons.image_outlined,
                              label: _filterLabel(ScanFilterMode.original, isSi),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Processing or OCR Status Banner
                  if (_isProcessing)
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFFBFDBFE)),
                      ),
                      child: Row(
                        children: [
                          const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5)),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              isSi
                                  ? 'ලේඛනය පිරිසිදු කර පැහැදිලි කරමින් & OCR පරීක්ෂා කරමින්...'
                                  : 'Straightening, cleaning shadows, enhancing dot-matrix text & verifying OCR...',
                              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: const Color(0xFF1E40AF)),
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (ocr != null)
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: ocr.isMatched
                            ? const Color(0xFFECFDF5)
                            : isMismatch
                                ? const Color(0xFFFEF2F2)
                                : const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: ocr.isMatched
                              ? const Color(0xFF86EFAC)
                              : isMismatch
                                  ? const Color(0xFFFCA5A5)
                                  : const Color(0xFFFDE68A),
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            ocr.isMatched
                                ? Icons.verified_rounded
                                : isMismatch
                                    ? Icons.gpp_bad_rounded
                                    : Icons.warning_amber_rounded,
                            color: ocr.isMatched
                                ? const Color(0xFF16A34A)
                                : isMismatch
                                    ? const Color(0xFFDC2626)
                                    : const Color(0xFFD97706),
                            size: 24,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  ocr.isMatched
                                      ? (isSi ? 'OCR තහවුරු විය: ඉන්වොයිස් අංකය ගැලපේ!' : 'OCR Verified: Invoice Number Matches!')
                                      : isMismatch
                                          ? (isSi ? 'අවවාදයයි: වැරදි ඉන්වොයිසියකි!' : 'Invoice Mismatch Detected — Blocked!')
                                          : (isSi ? 'ඉන්වොයිස් අංකය පැහැදිලිව කියවීමට නොහැකි විය' : 'Invoice Number Could Not Be Confidently Read'),
                                  style: GoogleFonts.inter(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: ocr.isMatched
                                        ? const Color(0xFF166534)
                                        : isMismatch
                                            ? const Color(0xFF991B1B)
                                            : const Color(0xFF92400E),
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  ocr.message,
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    color: ocr.isMatched
                                        ? const Color(0xFF15803D)
                                        : isMismatch
                                            ? const Color(0xFFB91C1C)
                                            : const Color(0xFFB45309),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 12),

                  // Preview Pages
                  ...List.generate(_pages.length, (i) {
                    final page = _pages[i];
                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Page ${i + 1} • ${_filterLabel(_filterMode, isSi)}',
                                  style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold),
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      icon: const Icon(Icons.crop_rounded, color: AppTheme.primaryBlue, size: 20),
                                      tooltip: isSi ? 'දාර නැවත සකසන්න' : 'Re-crop',
                                      padding: const EdgeInsets.symmetric(horizontal: 6),
                                      constraints: const BoxConstraints(),
                                      onPressed: _isProcessing ? null : () => _recropPage(i),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.rotate_right_rounded, color: AppTheme.primaryBlue, size: 20),
                                      tooltip: isSi ? '90° කරකවන්න' : 'Rotate 90°',
                                      padding: const EdgeInsets.symmetric(horizontal: 6),
                                      constraints: const BoxConstraints(),
                                      onPressed: _isProcessing ? null : () => _rotatePage(i),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.zoom_in_rounded, color: Color(0xFF475569), size: 20),
                                      tooltip: isSi ? 'විශාල කර බලන්න' : 'Zoom Inspect',
                                      padding: const EdgeInsets.symmetric(horizontal: 6),
                                      constraints: const BoxConstraints(),
                                      onPressed: () => _openFullScreenPreview(page.cleanedBytes, i + 1),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline, color: Color(0xFFDC2626), size: 20),
                                      padding: const EdgeInsets.only(left: 6),
                                      constraints: const BoxConstraints(),
                                      onPressed: _isProcessing
                                          ? null
                                          : () {
                                              setState(() {
                                                _pages.removeAt(i);
                                                if (_pages.isEmpty) {
                                                  _ocrResult = null;
                                                  _showCameraView = true;
                                                }
                                              });
                                              if (_pages.isNotEmpty) _runOcrVerification();
                                            },
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          GestureDetector(
                            onTap: () => _openFullScreenPreview(page.cleanedBytes, i + 1),
                            child: ClipRRect(
                              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(14)),
                              child: Image.memory(
                                page.cleanedBytes,
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),

                  // Action Buttons
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.camera_alt_outlined, size: 18),
                          label: Text(
                            isSi ? 'නැවත Scan / පිටුවක්' : 'Rescan / Add Page',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                          ),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: _isUploading ? null : () => setState(() => _showCameraView = true),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // Submit button (enabled ONLY on OCR Match)
                  ElevatedButton.icon(
                    icon: _isUploading
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.cloud_upload_rounded, size: 20),
                    label: Text(
                      _isUploading
                          ? (isSi ? 'PDF සකසා Upload කරමින්...' : 'Converting PDF & Uploading...')
                          : (isSi ? 'තහවුරු කර Google Drive වෙත Submit කරන්න' : 'Confirm & Upload ${a.invoiceNo}.pdf'),
                      style: GoogleFonts.inter(fontSize: 13.5, fontWeight: FontWeight.bold),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: canDirectSubmit ? () => _submitScan(verificationMode: 'OCR_MATCHED') : null,
                  ),

                  // Authorised Manual Verification Option when OCR cannot confidently read
                  if (isLowConfidence && !_isProcessing) ...[
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.admin_panel_settings_outlined, size: 18, color: Color(0xFFD97706)),
                      label: Text(
                        isSi
                            ? 'කළමනාකාරීත්ව අනුමැතිය (Manual Verification) ඉල්ලන්න'
                            : 'Request Authorised Manual Verification',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFFB45309)),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: Color(0xFFF59E0B)),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onPressed: _isUploading ? null : () => _submitScan(verificationMode: 'MANUAL_REQUEST'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFilterChip({
    required ScanFilterMode mode,
    required IconData icon,
    required String label,
  }) {
    final bool selected = _filterMode == mode;
    return Expanded(
      child: InkWell(
        onTap: _isProcessing || _filterMode == mode ? null : () => _applyFilterModeToAllPages(mode),
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
          decoration: BoxDecoration(
            color: selected ? const Color(0xFFECFDF5) : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? const Color(0xFF10B981) : const Color(0xFFE2E8F0),
              width: selected ? 1.6 : 1.0,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 18,
                color: selected ? const Color(0xFF059669) : const Color(0xFF64748B),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                  color: selected ? const Color(0xFF065F46) : const Color(0xFF475569),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ViewfinderBracketsPainter extends CustomPainter {
  const _ViewfinderBracketsPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final marginX = size.width * 0.08;
    final marginY = size.height * 0.10;
    final rect = Rect.fromLTRB(marginX, marginY, size.width - marginX, size.height - marginY);
    const len = 28.0;
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.78)
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    // Top-left
    canvas.drawLine(rect.topLeft, rect.topLeft + const Offset(len, 0), paint);
    canvas.drawLine(rect.topLeft, rect.topLeft + const Offset(0, len), paint);
    // Top-right
    canvas.drawLine(rect.topRight, rect.topRight + const Offset(-len, 0), paint);
    canvas.drawLine(rect.topRight, rect.topRight + const Offset(0, len), paint);
    // Bottom-right
    canvas.drawLine(rect.bottomRight, rect.bottomRight + const Offset(-len, 0), paint);
    canvas.drawLine(rect.bottomRight, rect.bottomRight + const Offset(0, -len), paint);
    // Bottom-left
    canvas.drawLine(rect.bottomLeft, rect.bottomLeft + const Offset(len, 0), paint);
    canvas.drawLine(rect.bottomLeft, rect.bottomLeft + const Offset(0, -len), paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
