import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import '../../providers/app_state.dart';
import '../../theme/app_theme.dart';

class InAppDocumentViewerScreen extends StatefulWidget {
  final String fileId;
  final String fileName;
  final String? driveViewUrl;

  const InAppDocumentViewerScreen({
    super.key,
    required this.fileId,
    required this.fileName,
    this.driveViewUrl,
  });

  @override
  State<InAppDocumentViewerScreen> createState() => _InAppDocumentViewerScreenState();
}

class _InAppDocumentViewerScreenState extends State<InAppDocumentViewerScreen> {
  bool _isLoading = true;
  Uint8List? _fileBytes;
  String _contentType = 'application/pdf';
  String? _errorMessage;
  bool _needsScriptUpdate = false;

  @override
  void initState() {
    super.initState();
    _loadDocumentContent();
  }

  Future<void> _loadDocumentContent() async {
    final appState = Provider.of<AppState>(context, listen: false);
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _needsScriptUpdate = false;
    });

    try {
      final url = '${appState.apiBaseUrl}/documents/drive/${Uri.encodeComponent(widget.fileId)}/content';
      final response = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 45));

      if (response.statusCode == 200) {
        final ct = response.headers['content-type'] ?? 'application/pdf';
        if (mounted) {
          setState(() {
            _fileBytes = response.bodyBytes;
            _contentType = ct;
            _isLoading = false;
          });
        }
        return;
      }

      String errMsg = 'Could not load document (HTTP ${response.statusCode}).';
      bool scriptFlag = false;
      try {
        final body = jsonDecode(response.body);
        if (body is Map) {
          errMsg = body['error']?.toString() ?? errMsg;
          scriptFlag = body['code']?.toString() == 'APPS_SCRIPT_NEEDS_DOWNLOAD_SUPPORT';
        }
      } catch (_) {}

      if (mounted) {
        setState(() {
          _errorMessage = errMsg;
          _needsScriptUpdate = scriptFlag;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = 'Failed to load document: $e';
          _isLoading = false;
        });
      }
    }
  }

  bool get _isPdf {
    if (_fileBytes != null && _fileBytes!.length >= 4) {
      if (_fileBytes![0] == 0x25 &&
          _fileBytes![1] == 0x50 &&
          _fileBytes![2] == 0x44 &&
          _fileBytes![3] == 0x46) {
        return true; // %PDF
      }
    }
    return _contentType.toLowerCase().contains('pdf') ||
        widget.fileName.toLowerCase().endsWith('.pdf');
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final isSi = appState.currentLanguage == 'si';

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isSi ? 'Scan කළ ලේඛනය' : 'Scanned Document Preview',
              style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
            ),
            Text(
              widget.fileName,
              style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFF94A3B8)),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: Colors.white),
            tooltip: isSi ? 'නැවත පූරණය කරන්න' : 'Reload',
            onPressed: _isLoading ? null : _loadDocumentContent,
          ),
        ],
      ),
      body: SafeArea(
        child: _isLoading
            ? Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const CircularProgressIndicator(color: Color(0xFF38BDF8)),
                    const SizedBox(height: 14),
                    Text(
                      isSi ? 'Google Drive වෙතින් ලේඛනය ගෙන එමින්...' : 'Loading document from Google Drive...',
                      style: GoogleFonts.inter(color: Colors.white70, fontSize: 13),
                    ),
                  ],
                ),
              )
            : _errorMessage != null || _fileBytes == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Container(
                        padding: const EdgeInsets.all(20),
                        constraints: const BoxConstraints(maxWidth: 440),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.description_outlined, size: 46, color: Color(0xFFD97706)),
                            const SizedBox(height: 12),
                            Text(
                              isSi ? 'ලේඛනය App එක තුළ පෙන්විය නොහැක' : 'In-App Preview Unavailable',
                              style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              _needsScriptUpdate
                                  ? (isSi
                                      ? 'App එක ඇතුළතම ලේඛන බැලීමට Admin විසින් Settings -> Cloud Settings -> Get Script Code හි ඇති අලුත් Apps Script code එක Update කර Deploy කළ යුතුය.'
                                      : (_errorMessage ?? ''))
                                  : (_errorMessage ?? 'Unable to load document.'),
                              style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textMuted, height: 1.45),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 16),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                ElevatedButton.icon(
                                  icon: const Icon(Icons.refresh, size: 16),
                                  label: Text(isSi ? 'නැවත උත්සාහ කරන්න' : 'Retry'),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppTheme.primaryBlue,
                                    foregroundColor: Colors.white,
                                  ),
                                  onPressed: _loadDocumentContent,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                : _isPdf
                    ? PdfPreview(
                        build: (_) async => _fileBytes!,
                        useActions: false,
                        allowPrinting: false,
                        allowSharing: false,
                        canChangeOrientation: false,
                        canChangePageFormat: false,
                        canDebug: false,
                        pdfFileName: widget.fileName,
                      )
                    : Container(
                        color: Colors.black,
                        width: double.infinity,
                        height: double.infinity,
                        child: InteractiveViewer(
                          minScale: 0.5,
                          maxScale: 5.0,
                          child: Center(
                            child: Image.memory(
                              _fileBytes!,
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                      ),
      ),
    );
  }
}
