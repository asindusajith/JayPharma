import 'dart:convert';
import 'dart:typed_data';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:provider/provider.dart';
import '../../models/receipt.dart';
import '../../providers/app_state.dart';
import '../../theme/app_theme.dart';

class UploadedDriveDocResult {
  final String fileId;
  final String fileName;
  final String webViewLink;

  const UploadedDriveDocResult({
    required this.fileId,
    required this.fileName,
    required this.webViewLink,
  });
}

class DocumentScanScreen extends StatefulWidget {
  final Receipt receipt;

  const DocumentScanScreen({super.key, required this.receipt});

  @override
  State<DocumentScanScreen> createState() => _DocumentScanScreenState();
}

class _DocumentScanScreenState extends State<DocumentScanScreen> {
  CameraController? _cameraController;
  bool _isCameraInitializing = true;
  String? _cameraError;
  FlashMode _flashMode = FlashMode.off;

  final List<Uint8List> _capturedPagesRaw = [];
  final List<Uint8List> _processedPages = [];
  bool _applyScanFilter = true;
  bool _isProcessingImage = false;
  bool _isCapturing = false;
  bool _isUploading = false;
  bool _showCameraView = true;

  late final TextEditingController _fileNameController;

  @override
  void initState() {
    super.initState();
    _fileNameController = TextEditingController(text: _buildDefaultFileName());
    _initCamera();
  }

  String _buildInvoiceNumbersString() {
    if (widget.receipt.allocatedInvoices.isEmpty) {
      return 'ADVANCE';
    }
    return widget.receipt.allocatedInvoices.map((e) => e.invoiceNo.trim()).where((s) => s.isNotEmpty).join('_');
  }

  String _buildDefaultFileName() {
    final invPart = _buildInvoiceNumbersString().replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_');
    final recPart = widget.receipt.manualReceiptNo.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_');
    final trimmedInv = invPart.length > 60 ? invPart.substring(0, 60) : invPart;
    return 'INV_${trimmedInv}_$recPart.pdf';
  }

  Future<void> _initCamera() async {
    setState(() {
      _isCameraInitializing = true;
      _cameraError = null;
    });
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        if (mounted) {
          setState(() {
            _isCameraInitializing = false;
            _cameraError = 'No camera detected on this device.';
          });
        }
        return;
      }

      final backCam = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        backCam,
        ResolutionPreset.high,
        enableAudio: false,
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _cameraController = controller;
        _isCameraInitializing = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _isCameraInitializing = false;
          _cameraError = 'Camera unavailable: $e';
        });
      }
    }
  }

  @override
  void dispose() {
    _cameraController?.dispose();
    _fileNameController.dispose();
    super.dispose();
  }

  Future<Uint8List> _processDocumentPage(Uint8List rawBytes, bool enhanceScan) async {
    try {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) return rawBytes;

      // Resize large camera photos so scanned PDF stays fast & compact (~300-500KB)
      img.Image working = decoded.width > 1400
          ? img.copyResize(decoded, width: 1400)
          : decoded;

      if (enhanceScan) {
        working = img.grayscale(working);
        working = img.adjustColor(working, contrast: 1.4, brightness: 1.05);
      }

      return Uint8List.fromList(img.encodeJpg(working, quality: 82));
    } catch (_) {
      return rawBytes;
    }
  }

  Future<void> _reprocessAllPages() async {
    if (_capturedPagesRaw.isEmpty) return;
    setState(() => _isProcessingImage = true);
    final updated = <Uint8List>[];
    for (final raw in _capturedPagesRaw) {
      updated.add(await _processDocumentPage(raw, _applyScanFilter));
    }
    if (mounted) {
      setState(() {
        _processedPages
          ..clear()
          ..addAll(updated);
        _isProcessingImage = false;
      });
    }
  }

  Future<void> _captureFromCamera() async {
    if (_cameraController == null || !_cameraController!.value.isInitialized || _isCapturing) return;
    setState(() => _isCapturing = true);
    try {
      final xFile = await _cameraController!.takePicture();
      final rawBytes = await xFile.readAsBytes();
      final processed = await _processDocumentPage(rawBytes, _applyScanFilter);
      if (mounted) {
        setState(() {
          _capturedPagesRaw.add(rawBytes);
          _processedPages.add(processed);
          _showCameraView = false;
        });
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

  Future<void> _pickFallbackFile() async {
    try {
      final picker = ImagePicker();
      final xFile = await picker.pickImage(source: ImageSource.gallery, imageQuality: 90);
      if (xFile == null) return;
      final rawBytes = await xFile.readAsBytes();
      final processed = await _processDocumentPage(rawBytes, _applyScanFilter);
      if (mounted) {
        setState(() {
          _capturedPagesRaw.add(rawBytes);
          _processedPages.add(processed);
          _showCameraView = false;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('File selection failed: $e'), backgroundColor: AppTheme.dangerRed),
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

  Future<Uint8List> _buildScannedPdf() async {
    final doc = pw.Document(
      title: _fileNameController.text.trim(),
      author: widget.receipt.collectorName,
    );
    for (final pageBytes in _processedPages) {
      final pdfImg = pw.MemoryImage(pageBytes);
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(14),
          build: (pw.Context ctx) {
            return pw.Center(
              child: pw.Image(pdfImg, fit: pw.BoxFit.contain),
            );
          },
        ),
      );
    }
    return doc.save();
  }

  Future<void> _uploadToGoogleDrive() async {
    if (_processedPages.isEmpty || _isUploading) return;
    final appState = Provider.of<AppState>(context, listen: false);
    final isSi = appState.currentLanguage == 'si';

    setState(() => _isUploading = true);
    try {
      final pdfBytes = await _buildScannedPdf();
      String fileName = _fileNameController.text.trim();
      if (fileName.isEmpty) fileName = _buildDefaultFileName();
      if (!fileName.toLowerCase().endsWith('.pdf')) fileName = '$fileName.pdf';

      final invoiceNumbers = widget.receipt.allocatedInvoices.isEmpty
          ? 'ADVANCE'
          : widget.receipt.allocatedInvoices.map((e) => e.invoiceNo).join(', ');

      final response = await http
          .post(
            Uri.parse('${appState.apiBaseUrl}/documents/upload-drive'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'receiptNo': widget.receipt.manualReceiptNo,
              'invoiceNumbers': invoiceNumbers,
              'customerName': widget.receipt.customerName,
              'collectorId': appState.collectorId,
              'fileName': fileName,
              'mimeType': 'application/pdf',
              'fileBase64': base64Encode(pdfBytes),
            }),
          )
          .timeout(const Duration(seconds: 45));

      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data['success'] == true) {
        if (mounted) {
          Navigator.pop(
            context,
            UploadedDriveDocResult(
              fileId: data['fileId']?.toString() ?? '',
              fileName: data['fileName']?.toString() ?? fileName,
              webViewLink: data['webViewLink']?.toString() ?? '',
            ),
          );
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(data['error']?.toString() ?? (isSi ? 'Google Drive upload අසාර්ථක විය.' : 'Google Drive upload failed.')),
              backgroundColor: AppTheme.dangerRed,
              duration: const Duration(seconds: 5),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isSi ? 'Upload දෝෂයකි: $e' : 'Upload error: $e'),
            backgroundColor: AppTheme.dangerRed,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final isSi = appState.currentLanguage == 'si';
    final invDisplay = widget.receipt.allocatedInvoices.isEmpty
        ? 'Receipt #${widget.receipt.manualReceiptNo}'
        : widget.receipt.allocatedInvoices.map((e) => e.invoiceNo).join(', ');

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
                isSi ? 'ලේඛන Scan කරන්න' : 'Scan Document Copy',
                style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
              ),
              Text(
                'Invoice: $invDisplay',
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
            if (_processedPages.isNotEmpty)
              TextButton(
                onPressed: () => setState(() => _showCameraView = false),
                child: Text(
                  'Preview (${_processedPages.length})',
                  style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold),
                ),
              ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: _isCameraInitializing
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
                                    _cameraError ?? (isSi ? 'කැමරාව විවෘත කළ නොහැක.' : 'Camera is unavailable.'),
                                    textAlign: TextAlign.center,
                                    style: GoogleFonts.inter(color: Colors.white70, fontSize: 13),
                                  ),
                                  const SizedBox(height: 20),
                                  ElevatedButton.icon(
                                    icon: const Icon(Icons.photo_library_rounded),
                                    label: Text(isSi ? 'පින්තූරයක් / Scan ගොනුවක් තෝරන්න' : 'Pick Image / Scan File'),
                                    onPressed: _pickFallbackFile,
                                  ),
                                ],
                              ),
                            ),
                          )
                        : Stack(
                            fit: StackFit.expand,
                            children: [
                              Center(child: CameraPreview(_cameraController!)),
                              // Document Alignment Guide Frame
                              IgnorePointer(
                                child: Container(
                                  margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: const Color(0xFF38BDF8).withValues(alpha: 0.85), width: 2),
                                  ),
                                  child: Align(
                                    alignment: Alignment.topCenter,
                                    child: Container(
                                      margin: const EdgeInsets.only(top: 10),
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: Colors.black54,
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                      child: Text(
                                        isSi ? 'ඉන්වොයිස් / රිසිට්පත රාමුව තුළ තබන්න' : 'Align Invoice / Signed Copy inside frame',
                                        style: GoogleFonts.inter(fontSize: 11, color: Colors.white),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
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
                      tooltip: isSi ? 'ගොනුවක් තෝරන්න' : 'Choose Image',
                      onPressed: _pickFallbackFile,
                    ),
                    GestureDetector(
                      onTap: (_isCapturing || _cameraController == null || !_cameraController!.value.isInitialized)
                          ? null
                          : _captureFromCamera,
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

    // Preview & Upload Screen
    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      appBar: AppBar(
        title: Text(
          isSi ? 'Scan පිටපත පරීක්ෂා කර Upload කරන්න' : 'Review & Upload Scan Copy',
          style: GoogleFonts.outfit(fontSize: 17, fontWeight: FontWeight.bold),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: _isUploading ? null : () => Navigator.pop(context),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 540),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Auto Rename File Name Box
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
                        Text(
                          isSi ? 'Google Drive ගොනු නාමය (Invoice අංකය සමඟ)' : 'Google Drive File Name (Auto-tagged with Invoice No)',
                          style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                        ),
                        const SizedBox(height: 6),
                        TextFormField(
                          controller: _fileNameController,
                          decoration: InputDecoration(
                            isDense: true,
                            prefixIcon: const Icon(Icons.picture_as_pdf, size: 18, color: Color(0xFFDC2626)),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                        const SizedBox(height: 8),
                        SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            isSi ? 'Document Scan Filter (පැහැදිලි කළු-සුදු පිටපත)' : 'Document Scan Filter (Crisp B&W Scan)',
                            style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                          value: _applyScanFilter,
                          onChanged: _isUploading
                              ? null
                              : (v) {
                                  setState(() => _applyScanFilter = v);
                                  _reprocessAllPages();
                                },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  if (_isProcessingImage)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(),
                      ),
                    )
                  else
                    ...List.generate(_processedPages.length, (index) {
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
                                    'Page ${index + 1} of ${_processedPages.length}',
                                    style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, color: Color(0xFFDC2626), size: 20),
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(),
                                    onPressed: _isUploading
                                        ? null
                                        : () {
                                            setState(() {
                                              _capturedPagesRaw.removeAt(index);
                                              _processedPages.removeAt(index);
                                              if (_processedPages.isEmpty) _showCameraView = true;
                                            });
                                          },
                                  ),
                                ],
                              ),
                            ),
                            ClipRRect(
                              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(14)),
                              child: Image.memory(
                                _processedPages[index],
                                fit: BoxFit.contain,
                              ),
                            ),
                          ],
                        ),
                      );
                    }),

                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.add_a_photo_rounded, size: 18),
                          label: Text(
                            isSi ? 'තව පිටුවක් එක් කරන්න' : 'Add Another Page',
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
                  const SizedBox(height: 12),

                  ElevatedButton.icon(
                    icon: _isUploading
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.add_to_drive_rounded, size: 20),
                    label: Text(
                      _isUploading
                          ? (isSi ? 'Google Drive වෙත Upload වෙමින්...' : 'Uploading to Google Drive...')
                          : (isSi ? 'Google Drive වෙත Upload කරන්න' : 'Upload to Google Drive'),
                      style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.bold),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: (_isUploading || _processedPages.isEmpty) ? null : _uploadToGoogleDrive,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
