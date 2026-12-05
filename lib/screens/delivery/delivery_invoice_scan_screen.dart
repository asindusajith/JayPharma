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
  bool _enhanceReadability = true;
  int _quarterTurns = 0;

  final List<Uint8List> _rawPages = [];
  final List<Uint8List> _cleanedPages = [];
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
      final ctrl = CameraController(backCam, ResolutionPreset.high, enableAudio: false);
      await ctrl.initialize();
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

  Future<void> _processAndVerifyPage(
    Uint8List rawBytes, {
    bool append = true,
    int replaceIdx = -1,
    List<Offset>? customCorners,
  }) async {
    setState(() {
      _isProcessing = true;
      _showCameraView = false;
    });

    try {
      final processed = await DocumentProcessorService.processScannedPage(
        rawBytes,
        customCorners: customCorners,
        quarterTurns: _quarterTurns,
        enhanceReadability: _enhanceReadability,
      );

      if (!mounted) return;
      setState(() {
        if (append) {
          _rawPages.add(rawBytes);
          _cleanedPages.add(processed.cleanedImageBytes);
        } else if (replaceIdx >= 0 && replaceIdx < _cleanedPages.length) {
          _cleanedPages[replaceIdx] = processed.cleanedImageBytes;
        }
      });

      // Run OCR across the first page (or all pages combined)
      await _runOcrVerification();
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _runOcrVerification() async {
    if (_cleanedPages.isEmpty) return;
    // Check OCR across captured pages until a match or strongest candidate is found
    OcrVerificationResult? bestResult;
    final combinedText = StringBuffer();

    for (final pageBytes in _cleanedPages) {
      final res = await OcrService.verifyInvoiceFromImage(
        imageBytes: pageBytes,
        targetInvoiceNo: widget.assignment.invoiceNo,
      );
      combinedText.writeln(res.fullText);
      if (res.isMatched) {
        bestResult = res;
        break;
      }
      bestResult ??= res;
    }

    if (bestResult != null && !bestResult.isMatched && _cleanedPages.length > 1) {
      bestResult = OcrInvoiceMatcher.verify(
        targetInvoiceNo: widget.assignment.invoiceNo,
        rawOcrText: combinedText.toString(),
      );
    }

    if (mounted) {
      setState(() => _ocrResult = bestResult);
    }
  }

  Future<void> _reprocessAll() async {
    if (_rawPages.isEmpty) return;
    setState(() => _isProcessing = true);
    try {
      final updated = <Uint8List>[];
      for (final raw in _rawPages) {
        final processed = await DocumentProcessorService.processScannedPage(
          raw,
          quarterTurns: _quarterTurns,
          enhanceReadability: _enhanceReadability,
        );
        updated.add(processed.cleanedImageBytes);
      }
      if (!mounted) return;
      setState(() {
        _cleanedPages
          ..clear()
          ..addAll(updated);
      });
      await _runOcrVerification();
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _capturePhoto() async {
    if (_cameraController == null || !_cameraController!.value.isInitialized || _isCapturing) return;
    setState(() => _isCapturing = true);
    try {
      final file = await _cameraController!.takePicture();
      final bytes = await file.readAsBytes();
      if (mounted) {
        final cropResult = await Navigator.push<_CropResult>(
          context,
          MaterialPageRoute(builder: (_) => _InteractiveCropScreen(rawBytes: bytes)),
        );
        if (cropResult != null && mounted) {
          _quarterTurns = cropResult.quarterTurns;
          await _processAndVerifyPage(bytes, append: true, customCorners: cropResult.corners);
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
    try {
      final picker = ImagePicker();
      final file = await picker.pickImage(source: ImageSource.gallery, imageQuality: 95);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (mounted) {
        final cropResult = await Navigator.push<_CropResult>(
          context,
          MaterialPageRoute(builder: (_) => _InteractiveCropScreen(rawBytes: bytes)),
        );
        if (cropResult != null && mounted) {
          _quarterTurns = cropResult.quarterTurns;
          await _processAndVerifyPage(bytes, append: true, customCorners: cropResult.corners);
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

  Future<void> _submitScan({required String verificationMode}) async {
    if (_cleanedPages.isEmpty || _isUploading) return;
    final appState = Provider.of<AppState>(context, listen: false);
    final isSi = appState.currentLanguage == 'si';

    setState(() => _isUploading = true);
    try {
      final pdfBytes = await DocumentProcessorService.buildCleanPdf(
        _cleanedPages,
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
        // Offline / connectivity unavailable: save securely on device for auto-upload when online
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
            if (_cleanedPages.isNotEmpty)
              TextButton(
                onPressed: () => setState(() => _showCameraView = false),
                child: Text(
                  'Preview (${_cleanedPages.length})',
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
                        : Center(
                            child: AspectRatio(
                              aspectRatio: _cameraController!.value.aspectRatio > 0
                                  ? _cameraController!.value.aspectRatio
                                  : (3 / 4),
                              child: CameraPreview(_cameraController!),
                            ),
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
                          color: _isCapturing ? Colors.grey : const Color(0xFF0284C7),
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

                  // Document Processing Controls
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: SwitchListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              isSi ? 'ස්වයංක්‍රීය Scan පිරිසිදු කිරීම' : 'Auto Edge & Shadow Clean',
                              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                            subtitle: Text(
                              isSi ? 'අත්සන් සහ මුද්‍රා වෙනස් නොකර පැහැදිලි කරයි' : 'Preserves signatures & stamps intact',
                              style: GoogleFonts.inter(fontSize: 10.5, color: AppTheme.textMuted),
                            ),
                            value: _enhanceReadability,
                            onChanged: _isProcessing
                                ? null
                                : (v) {
                                    setState(() => _enhanceReadability = v);
                                    _reprocessAll();
                                  },
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.rotate_right_rounded, color: AppTheme.primaryBlue),
                          tooltip: isSi ? '90° කරකවන්න' : 'Rotate 90°',
                          onPressed: _isProcessing
                              ? null
                              : () {
                                  setState(() => _quarterTurns = (_quarterTurns + 1) % 4);
                                  _reprocessAll();
                                },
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
                                  ? 'ලේඛනයේ දාර හඳුනාගෙන පිරිසිදු කර OCR මඟින් ඉන්වොයිස් අංකය පරීක්ෂා කරමින්...'
                                  : 'Detecting paper edges, straightening, cleaning shadows & verifying Invoice No via OCR...',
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
                  ...List.generate(_cleanedPages.length, (i) {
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
                                  'Cleaned Scan Preview • Page ${i + 1}',
                                  style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline, color: Color(0xFFDC2626), size: 20),
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(),
                                  onPressed: () {
                                    setState(() {
                                      _rawPages.removeAt(i);
                                      _cleanedPages.removeAt(i);
                                      if (_cleanedPages.isEmpty) {
                                        _ocrResult = null;
                                        _showCameraView = true;
                                      }
                                    });
                                    if (_cleanedPages.isNotEmpty) _runOcrVerification();
                                  },
                                ),
                              ],
                            ),
                          ),
                          ClipRRect(
                            borderRadius: const BorderRadius.vertical(bottom: Radius.circular(14)),
                            child: Image.memory(_cleanedPages[i], fit: BoxFit.contain),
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
}

class _CropResult {
  final List<Offset> corners;
  final int quarterTurns;
  const _CropResult(this.corners, this.quarterTurns);
}

class _InteractiveCropScreen extends StatefulWidget {
  final Uint8List rawBytes;
  const _InteractiveCropScreen({required this.rawBytes});

  @override
  State<_InteractiveCropScreen> createState() => _InteractiveCropScreenState();
}

class _InteractiveCropScreenState extends State<_InteractiveCropScreen> {
  List<Offset> _corners = [
    const Offset(0.08, 0.12),
    const Offset(0.92, 0.12),
    const Offset(0.92, 0.88),
    const Offset(0.08, 0.88),
  ];
  int _quarterTurns = 0;
  int? _draggingIndex;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        title: Text('Crop & Align', style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.bold)),
        actions: [
          TextButton(
            onPressed: () {
              setState(() {
                _corners = const [
                  Offset(0.02, 0.02),
                  Offset(0.98, 0.02),
                  Offset(0.98, 0.98),
                  Offset(0.02, 0.98),
                ];
              });
            },
            child: const Text('All', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth;
                final h = constraints.maxHeight;
                return GestureDetector(
                  onPanStart: (details) {
                    final pos = details.localPosition;
                    int? bestIdx;
                    double bestDist = 48.0;
                    for (int i = 0; i < 4; i++) {
                      final pt = Offset(_corners[i].dx * w, _corners[i].dy * h);
                      final d = (pt - pos).distance;
                      if (d < bestDist) {
                        bestDist = d;
                        bestIdx = i;
                      }
                    }
                    setState(() => _draggingIndex = bestIdx);
                  },
                  onPanUpdate: (details) {
                    if (_draggingIndex == null) return;
                    final nx = (details.localPosition.dx / w).clamp(0.02, 0.98);
                    final ny = (details.localPosition.dy / h).clamp(0.02, 0.98);
                    setState(() {
                      _corners[_draggingIndex!] = Offset(nx, ny);
                    });
                  },
                  onPanEnd: (_) => setState(() => _draggingIndex = null),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      RotatedBox(
                        quarterTurns: _quarterTurns,
                        child: Image.memory(widget.rawBytes, fit: BoxFit.contain),
                      ),
                      CustomPaint(
                        painter: _CropOverlayPainter(_corners),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          Container(
            color: const Color(0xFF0F172A),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton.icon(
                  onPressed: () => setState(() => _quarterTurns = (_quarterTurns + 3) % 4),
                  icon: const Icon(Icons.rotate_left, color: Colors.white),
                  label: const Text('Left', style: TextStyle(color: Colors.white)),
                ),
                TextButton.icon(
                  onPressed: () => setState(() => _quarterTurns = (_quarterTurns + 1) % 4),
                  icon: const Icon(Icons.rotate_right, color: Colors.white),
                  label: const Text('Right', style: TextStyle(color: Colors.white)),
                ),
                ElevatedButton.icon(
                  onPressed: () => Navigator.pop(context, _CropResult(_corners, _quarterTurns)),
                  icon: const Icon(Icons.arrow_forward),
                  label: const Text('Next'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CropOverlayPainter extends CustomPainter {
  final List<Offset> corners;
  _CropOverlayPainter(this.corners);

  @override
  void paint(Canvas canvas, Size size) {
    final pts = corners.map((c) => Offset(c.dx * size.width, c.dy * size.height)).toList();
    final linePaint = Paint()
      ..color = const Color(0xFF10B981)
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;

    final path = Path()
      ..moveTo(pts[0].dx, pts[0].dy)
      ..lineTo(pts[1].dx, pts[1].dy)
      ..lineTo(pts[2].dx, pts[2].dy)
      ..lineTo(pts[3].dx, pts[3].dy)
      ..close();
    canvas.drawPath(path, linePaint);

    final handlePaint = Paint()..color = const Color(0xFF10B981);
    final borderPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;

    for (final pt in pts) {
      canvas.drawCircle(pt, 10, handlePaint);
      canvas.drawCircle(pt, 10, borderPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _CropOverlayPainter oldDelegate) => true;
}
