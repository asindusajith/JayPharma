import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import '../../models/app_user.dart';
import '../../models/delivery_models.dart';
import '../../providers/app_state.dart';
import '../../services/ocr_service.dart';
import '../../theme/app_theme.dart';
import '../payment/in_app_document_viewer_screen.dart';

class HeadOfficeDeliveryView extends StatefulWidget {
  final TabController tabController;

  const HeadOfficeDeliveryView({
    super.key,
    required this.tabController,
  });

  @override
  State<HeadOfficeDeliveryView> createState() => HeadOfficeDeliveryViewState();
}

class HeadOfficeDeliveryViewState extends State<HeadOfficeDeliveryView> {
  // Upload tab state
  bool _isParsing = false;
  double _parseProgress = 0.0;
  String _parseStatus = '';
  bool _isConfirming = false;
  String? _pickedFileName;
  String? _parseError;
  ParsedTruckSheet? _parsedSheet;
  String? _selectedCollectorId;
  final TextEditingController _dateEditController = TextEditingController();
  final TextEditingController _driverEditController = TextEditingController();
  final TextEditingController _routeEditController = TextEditingController();
  final TextEditingController _vehicleEditController = TextEditingController();

  // Reconciliation & Archive tab state
  bool _isLoadingRecon = false;
  String? _reconError;
  ReconciliationSummary _summary = const ReconciliationSummary();
  List<DeliveryAssignment> _items = [];
  final TextEditingController _searchController = TextEditingController();
  String _selectedStatusFilter = 'ALL';
  String _selectedDateFilter = ''; // empty = all dates
  String _selectedCollectorFilter = ''; // empty = all collectors
  bool _onlyManualPending = false;
  String? _downloadingId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final appState = Provider.of<AppState>(context, listen: false);
      if (appState.allUsers.isEmpty) {
        appState.fetchAllUsers();
      }
      refreshReconciliation();
    });
  }

  @override
  void dispose() {
    _dateEditController.dispose();
    _driverEditController.dispose();
    _routeEditController.dispose();
    _vehicleEditController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> refreshReconciliation() async {
    final appState = Provider.of<AppState>(context, listen: false);
    if (mounted) {
      setState(() {
        _isLoadingRecon = true;
        _reconError = null;
      });
    }

    try {
      final queryParams = <String, String>{};
      final search = _searchController.text.trim();
      if (search.isNotEmpty) queryParams['search'] = search;
      if (_selectedDateFilter.isNotEmpty) queryParams['date'] = _selectedDateFilter;
      if (_selectedCollectorFilter.isNotEmpty) queryParams['collectorId'] = _selectedCollectorFilter;
      if (_selectedStatusFilter != 'ALL') queryParams['status'] = _selectedStatusFilter;

      final uri = Uri.parse('${appState.apiBaseUrl}/delivery/reconciliation').replace(
        queryParameters: queryParams.isEmpty ? null : queryParams,
      );

      final res = await http.get(uri).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final rawSummary = (data['summary'] as Map<String, dynamic>?) ?? const {};
        final rawItems = (data['items'] as List<dynamic>?) ?? const [];
        if (mounted) {
          setState(() {
            _summary = ReconciliationSummary.fromJson(rawSummary);
            _items = rawItems
                .map((e) => DeliveryAssignment.fromJson(e as Map<String, dynamic>))
                .toList();
          });
        }
      } else {
        if (mounted) {
          setState(() => _reconError = 'Server error (${res.statusCode})');
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _reconError = 'Failed to load reconciliation: $e');
      }
    } finally {
      if (mounted) setState(() => _isLoadingRecon = false);
    }
  }

  Future<void> _pickAndParseTruckSheet() async {
    final appState = Provider.of<AppState>(context, listen: false);
    if (appState.allUsers.isEmpty) {
      await appState.fetchAllUsers();
    }

    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'xlsx', 'xlsm', 'csv'],
      );
      if (picked.isEmpty) return;

      final file = picked.first;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        if (mounted) {
          setState(() => _parseError = 'Unable to read file bytes from "${file.name}".');
        }
        return;
      }

      setState(() {
        _isParsing = true;
        _parseProgress = 0.15;
        _parseStatus = 'Uploading & reading truck sheet...';
        _parseError = null;
        _pickedFileName = file.name;
        _parsedSheet = null;
      });

      var res = await http
          .post(
            Uri.parse('${appState.apiBaseUrl}/delivery/truck-sheets/parse'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'fileName': file.name,
              'fileBase64': base64Encode(bytes),
            }),
          )
          .timeout(const Duration(seconds: 30));

      var data = jsonDecode(res.body) as Map<String, dynamic>;

      // If PDF is scanned/image-only (0 embedded text words), rasterize + OCR on device/browser
      // Automatically try 0°, 90°, 270°, 180° so rotated/sideways PDFs always parse cleanly.
      if ((res.statusCode != 200 || data['success'] != true) &&
          data['needsOcr'] == true &&
          file.name.toLowerCase().endsWith('.pdf')) {
        if (mounted) {
          setState(() {
            _parseProgress = 0.30;
            _parseStatus = 'Scanned PDF detected. Rendering pages...';
          });
        }
        final ocrBuf = StringBuffer();
        int pageIdx = 0;
        await for (final page in Printing.raster(bytes, dpi: 300)) {
          pageIdx++;
          final pngBytes = await page.toPng();
          String bestText = '';
          int bestScore = -1;
          final decoded = img.decodeImage(pngBytes);

          const angles = [0, 90, 270, 180];
          for (int ai = 0; ai < angles.length; ai++) {
            final angle = angles[ai];
            if (mounted) {
              setState(() {
                _parseProgress = 0.35 + ((ai + 1) / angles.length) * 0.45;
                _parseStatus = 'Scanning page $pageIdx (${angle}°)...';
              });
            }
            Uint8List candidateBytes = pngBytes;
            if (decoded != null) {
              final oriented = angle != 0 ? img.copyRotate(decoded, angle: angle) : decoded.clone();
              img.adjustColor(oriented, contrast: 1.35, brightness: 1.05);
              candidateBytes = Uint8List.fromList(img.encodePng(oriented));
            }
            final ocrRes = await OcrService.verifyInvoiceFromImage(
              imageBytes: candidateBytes,
              targetInvoiceNo: '',
            );
            final text = ocrRes.fullText.trim();
            final lower = text.toLowerCase();
            int score = text.length;
            if (lower.contains('invoice')) score += 5000;
            if (lower.contains('customer')) score += 5000;
            if (lower.contains('truck sheet')) score += 3000;
            if (score > bestScore) {
              bestScore = score;
              bestText = text;
            }
            if (lower.contains('invoice') && lower.contains('customer')) {
              break;
            }
          }

          if (bestText.isNotEmpty) {
            ocrBuf.writeln(bestText);
          }
        }
        final extractedText = ocrBuf.toString().trim();
        if (extractedText.isNotEmpty) {
          if (mounted) {
            setState(() {
              _parseProgress = 0.88;
              _parseStatus = 'Extracting invoices & totals...';
            });
          }
          res = await http
              .post(
                Uri.parse('${appState.apiBaseUrl}/delivery/truck-sheets/parse'),
                headers: const {'Content-Type': 'application/json'},
                body: jsonEncode({
                  'fileName': file.name,
                  'fileBase64': base64Encode(bytes),
                  'ocrText': extractedText,
                }),
              )
              .timeout(const Duration(seconds: 30));
          data = jsonDecode(res.body) as Map<String, dynamic>;
        }
      }
      if (res.statusCode == 200 && data['success'] == true) {
        final parsed = ParsedTruckSheet.fromJson(data);
        final matchedCollector = _matchCollectorId(parsed, appState.allUsers);
        if (mounted) {
          setState(() {
            _parsedSheet = parsed;
            _selectedCollectorId = matchedCollector;
            _dateEditController.text = parsed.deliveryDate;
            _driverEditController.text = parsed.driverName;
            _routeEditController.text = parsed.routeName;
            _vehicleEditController.text = parsed.vehicleNumber;
          });
        }
      } else {
        if (mounted) {
          setState(() => _parseError = data['error']?.toString() ?? data['message']?.toString() ?? 'Could not parse truck sheet.');
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _parseError = 'Parse error: $e');
      }
    } finally {
      if (mounted) setState(() => _isParsing = false);
    }
  }

  String? _matchCollectorId(ParsedTruckSheet parsed, List<AppUser> users) {
    final activeCollectors = _availableCollectors(users);
    if (activeCollectors.isEmpty) return parsed.collectorId;

    if (parsed.collectorId != null && parsed.collectorId!.trim().isNotEmpty) {
      final exact = activeCollectors.where(
        (u) => u.collectorId.toLowerCase() == parsed.collectorId!.trim().toLowerCase(),
      );
      if (exact.isNotEmpty) return exact.first.collectorId;
    }

    final parsedName = parsed.collectorName.trim().toLowerCase();
    if (parsedName.isNotEmpty) {
      for (final u in activeCollectors) {
        final full = u.fullName.trim().toLowerCase();
        final uname = u.username.trim().toLowerCase();
        if (full == parsedName || uname == parsedName || full.contains(parsedName) || parsedName.contains(full)) {
          return u.collectorId;
        }
      }
    }
    return activeCollectors.first.collectorId;
  }

  List<AppUser> _availableCollectors(List<AppUser> users) {
    final collectors = users.where((u) => u.isActive && u.isCollector && u.collectorId.isNotEmpty).toList();
    if (collectors.isNotEmpty) return collectors;
    return users.where((u) => u.isActive && u.collectorId.isNotEmpty).toList();
  }

  Future<void> _confirmTruckSheet() async {
    final parsed = _parsedSheet;
    if (parsed == null || parsed.rows.isEmpty) return;

    final appState = Provider.of<AppState>(context, listen: false);
    final collectors = _availableCollectors(appState.allUsers);
    final chosenId = (_selectedCollectorId ?? '').trim();
    if (chosenId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a Cash Collector to assign invoices.')),
      );
      return;
    }

    final matchedUser = collectors.where((u) => u.collectorId == chosenId).toList();
    final collectorName = matchedUser.isNotEmpty
        ? (matchedUser.first.fullName.isNotEmpty ? matchedUser.first.fullName : matchedUser.first.username)
        : (parsed.collectorName.isNotEmpty ? parsed.collectorName : chosenId);

    setState(() => _isConfirming = true);
    try {
      final res = await http
          .post(
            Uri.parse('${appState.apiBaseUrl}/delivery/truck-sheets/confirm'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'deliveryDate': _dateEditController.text.trim().isNotEmpty
                  ? _dateEditController.text.trim()
                  : DateFormat('yyyy-MM-dd').format(DateTime.now()),
              'driverName': _driverEditController.text.trim(),
              'collectorId': chosenId,
              'collectorName': collectorName,
              'routeName': _routeEditController.text.trim(),
              'vehicleNumber': _vehicleEditController.text.trim(),
              'sourceFileName': _pickedFileName ?? 'TruckSheet',
              'uploadedBy': appState.currentUser.fullName.isNotEmpty
                  ? appState.currentUser.fullName
                  : appState.currentUser.username,
              'rows': parsed.rows.map((r) => r.toJson()).toList(),
            }),
          )
          .timeout(const Duration(seconds: 25));

      final data = jsonDecode(res.body) as Map<String, dynamic>;
      if (res.statusCode == 200 && data['success'] == true) {
        final inserted = data['inserted'] ?? 0;
        final skipped = data['skippedDuplicates'] ?? 0;
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppTheme.successGreen,
              content: Text(
                'Assigned $inserted invoice(s) to $collectorName${skipped > 0 ? ' ($skipped duplicate skipped)' : ''}.',
              ),
            ),
          );
          setState(() {
            _parsedSheet = null;
            _pickedFileName = null;
          });
          await refreshReconciliation();
          widget.tabController.animateTo(1);
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppTheme.dangerRed,
              content: Text(data['message']?.toString() ?? 'Failed to assign truck sheet.'),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: AppTheme.dangerRed, content: Text('Confirm error: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isConfirming = false);
    }
  }

  Future<void> _downloadPdf(DeliveryAssignment item) async {
    if (item.driveFileId == null || item.driveFileId!.isEmpty) return;
    final appState = Provider.of<AppState>(context, listen: false);
    setState(() => _downloadingId = '${item.id}');
    try {
      final url = '${appState.apiBaseUrl}/documents/drive/${Uri.encodeComponent(item.driveFileId!)}/content';
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 30));
      if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
        final fileName = (item.driveFileName != null && item.driveFileName!.isNotEmpty)
            ? item.driveFileName!
            : '${item.invoiceNo}.pdf';
        await Printing.sharePdf(bytes: res.bodyBytes, filename: fileName);
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppTheme.dangerRed,
              content: Text('Unable to download PDF (HTTP ${res.statusCode})'),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: AppTheme.dangerRed, content: Text('Download failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _downloadingId = null);
    }
  }

  Future<void> _authorizeAssignment(
    DeliveryAssignment item,
    String action, {
    required String title,
    required String hint,
    bool requireNotes = false,
    bool isDestructive = false,
    List<String> quickReasons = const [],
  }) async {
    final notesController = TextEditingController();
    String? validationError;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(title, style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Invoice: ${item.invoiceNo} — ${item.customerName}',
                  style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textMuted),
                ),
                if (quickReasons.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: quickReasons
                        .map(
                          (reason) => ActionChip(
                            label: Text(reason, style: GoogleFonts.inter(fontSize: 11)),
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              setDialogState(() {
                                notesController.text = reason;
                                validationError = null;
                              });
                            },
                          ),
                        )
                        .toList(),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: notesController,
                  maxLines: 3,
                  onChanged: (_) {
                    if (validationError != null) {
                      setDialogState(() => validationError = null);
                    }
                  },
                  decoration: InputDecoration(
                    labelText: hint,
                    errorText: validationError,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              style: isDestructive
                  ? ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFBE123C),
                      foregroundColor: Colors.white,
                    )
                  : null,
              onPressed: () {
                if (requireNotes && notesController.text.trim().isEmpty) {
                  setDialogState(() {
                    validationError = 'Please enter a reason before continuing.';
                  });
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Confirm'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) {
      notesController.dispose();
      return;
    }

    final notes = notesController.text.trim();
    notesController.dispose();

    final appState = Provider.of<AppState>(context, listen: false);
    final actor = appState.currentUser.fullName.isNotEmpty
        ? appState.currentUser.fullName
        : appState.currentUser.username;

    try {
      final res = await http
          .post(
            Uri.parse('${appState.apiBaseUrl}/delivery/assignments/${item.id}/authorize'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'action': action,
              'authorizedBy': actor,
              'actorCollectorId': appState.currentUser.collectorId,
              'notes': notes,
            }),
          )
          .timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(backgroundColor: AppTheme.successGreen, content: Text('Updated ${item.invoiceNo}.')),
          );
        }
        await refreshReconciliation();
      } else {
        String errMsg = 'Update failed (${res.statusCode})';
        try {
          final errJson = jsonDecode(res.body);
          if (errJson is Map) {
            errMsg = errJson['error']?.toString() ?? errJson['message']?.toString() ?? errMsg;
          }
        } catch (_) {}
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(backgroundColor: AppTheme.dangerRed, content: Text(errMsg)),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: AppTheme.dangerRed, content: Text('Error: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final isSi = appState.currentLanguage == 'si';

    return TabBarView(
      controller: widget.tabController,
      children: [
        _buildUploadTab(appState, isSi),
        _buildReconciliationTab(appState, isSi),
      ],
    );
  }

  Widget _buildUploadTab(AppState appState, bool isSi) {
    final collectors = _availableCollectors(appState.allUsers);
    final parsed = _parsedSheet;
    final isDesktop = MediaQuery.of(context).size.width >= 900;

    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(
        horizontal: isDesktop ? 28 : 16,
        vertical: isDesktop ? 24 : 16,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1240),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: EdgeInsets.all(isDesktop ? 22 : 16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppTheme.primaryBlue.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.upload_file, color: AppTheme.primaryBlue),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isSi ? 'දෛනික ට්‍රක් පත්‍රය (Truck Sheet) උඩුගත කරන්න' : 'Upload Daily Truck Sheet',
                                style: GoogleFonts.inter(
                                  fontSize: isDesktop ? 17 : 15,
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.textDark,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                isSi
                                    ? 'PDF (Google Sheets Truck Sheet), Excel (.xlsx) හෝ .csv ගොනු තෝරන්න.'
                                    : 'Supports Jay Pharma PDF truck sheets, Excel (.xlsx), and .csv files.',
                                style: GoogleFonts.inter(fontSize: 12.5, color: AppTheme.textMuted),
                              ),
                            ],
                          ),
                        ),
                        if (isDesktop) ...[
                          const SizedBox(width: 16),
                          ElevatedButton.icon(
                            onPressed: _isParsing ? null : _pickAndParseTruckSheet,
                            icon: _isParsing
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                  )
                                : const Icon(Icons.folder_open),
                            label: Text(
                              _isParsing
                                  ? (isSi ? 'පත්‍රය කියවමින් පවතී...' : 'Parsing Truck Sheet...')
                                  : (isSi ? 'Truck Sheet ගොනුව තෝරන්න' : 'Select Truck Sheet File'),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.primaryBlue,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (!isDesktop) ...[
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: _isParsing ? null : _pickAndParseTruckSheet,
                          icon: _isParsing
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.folder_open),
                          label: Text(
                            _isParsing
                                ? (isSi ? 'පත්‍රය කියවමින් පවතී...' : 'Parsing Truck Sheet...')
                                : (isSi ? 'Truck Sheet ගොනුව තෝරන්න' : 'Select Truck Sheet File'),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primaryBlue,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                    ],
                if (_isParsing) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.backgroundLight,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.grey.shade200),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                _parseStatus.isNotEmpty ? _parseStatus : 'Preparing...',
                                style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textDark),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Text(
                              '${(_parseProgress * 100).round()}%',
                              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.primaryBlue),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: _parseProgress > 0 ? _parseProgress : null,
                            minHeight: 7,
                            backgroundColor: Colors.grey.shade300,
                            valueColor: const AlwaysStoppedAnimation<Color>(AppTheme.primaryBlue),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_pickedFileName != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Icon(Icons.description, size: 16, color: AppTheme.textMuted),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _pickedFileName!,
                          style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
                if (_parseError != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.dangerRed.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(_parseError!, style: GoogleFonts.inter(fontSize: 12, color: AppTheme.dangerRed)),
                  ),
                ],
              ],
            ),
          ),
          if (parsed != null) ...[
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.grey.shade200),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isSi ? 'හඳුනාගත් ට්‍රක් පත්‍ර විස්තර' : 'Extracted Truck Sheet Details',
                    style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: collectors.any((c) => c.collectorId == _selectedCollectorId)
                        ? _selectedCollectorId
                        : null,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: isSi ? 'අදාළ Cash Collector තෝරන්න *' : 'Assign to Cash Collector *',
                      border: const OutlineInputBorder(),
                    ),
                    items: collectors
                        .map(
                          (u) => DropdownMenuItem<String>(
                            value: u.collectorId,
                            child: Text(
                              '${u.fullName.isNotEmpty ? u.fullName : u.username} (${u.collectorId})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (val) => setState(() => _selectedCollectorId = val),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _dateEditController,
                          decoration: InputDecoration(
                            labelText: isSi ? 'දිනය (YYYY-MM-DD)' : 'Delivery Date',
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _driverEditController,
                          decoration: InputDecoration(
                            labelText: isSi ? 'රියදුරු (Driver)' : 'Driver',
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _routeEditController,
                          decoration: InputDecoration(
                            labelText: isSi ? 'මාර්ගය (Route)' : 'Route',
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _vehicleEditController,
                          decoration: InputDecoration(
                            labelText: isSi ? 'වාහන අංකය' : 'Vehicle No',
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryBlue.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _miniStat('Invoices', '${parsed.rows.length}'),
                        _miniStat('Outlets', '${parsed.totalOutlets}'),
                        _miniStat('Total Value', 'Rs. ${NumberFormat('#,##0.00').format(parsed.totalValue)}'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    isSi ? 'ඉන්වොයිසි පෙරදසුන (${parsed.rows.length})' : 'Invoice Rows Preview (${parsed.rows.length})',
                    style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 300),
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.grey.shade200),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: parsed.rows.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, idx) {
                        final r = parsed.rows[idx];
                        return ListTile(
                          dense: true,
                          leading: CircleAvatar(
                            radius: 13,
                            backgroundColor: AppTheme.primaryBlue.withValues(alpha: 0.1),
                            child: Text(
                              '${r.rowNo > 0 ? r.rowNo : idx + 1}',
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                            ),
                          ),
                          title: Text(
                            '${r.invoiceNo}  •  ${r.customerName}',
                            style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            [
                              if (r.customerCode.isNotEmpty) 'Code: ${r.customerCode}',
                              if (r.town.isNotEmpty) r.town,
                              if (r.remarks.isNotEmpty) r.remarks,
                            ].join(' · '),
                            style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted),
                          ),
                          trailing: Text(
                            'Rs. ${NumberFormat('#,##0.00').format(r.invoiceAmount)}',
                            style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _isConfirming ? null : _confirmTruckSheet,
                      icon: _isConfirming
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.check_circle),
                      label: Text(
                        _isConfirming
                            ? (isSi ? 'සුරකිමින්...' : 'Assigning...')
                            : (isSi ? 'තහවුරු කර Collector වෙත යවන්න' : 'Confirm & Assign to Collector'),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.successGreen,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    ),
  ),
    );
  }

  Widget _buildReconciliationTab(AppState appState, bool isSi) {
    final collectors = _availableCollectors(appState.allUsers);
    final displayedItems = _onlyManualPending
        ? _items.where((i) => i.isPendingManualVerification).toList()
        : _items;
    final isDesktop = MediaQuery.of(context).size.width >= 900;

    return RefreshIndicator(
      onRefresh: refreshReconciliation,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1240),
          child: ListView(
            padding: EdgeInsets.symmetric(
              horizontal: isDesktop ? 28 : 14,
              vertical: isDesktop ? 24 : 14,
            ),
            children: [
          // Search & Date / Collector Filters
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchController,
                  onSubmitted: (_) => refreshReconciliation(),
                  decoration: InputDecoration(
                    hintText: isSi
                        ? 'Invoice, Customer Name, Code හෝ Collector සොයන්න...'
                        : 'Search invoice, customer, code, collector...',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: _searchController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 18),
                            onPressed: () {
                              _searchController.clear();
                              refreshReconciliation();
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: Colors.grey.shade300),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: refreshReconciliation,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryBlue,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                child: const Icon(Icons.search, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final now = DateTime.now();
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: DateTime.tryParse(_selectedDateFilter) ?? now,
                      firstDate: DateTime(now.year - 2),
                      lastDate: DateTime(now.year + 1),
                    );
                    if (picked != null) {
                      setState(() => _selectedDateFilter = DateFormat('yyyy-MM-dd').format(picked));
                      refreshReconciliation();
                    }
                  },
                  icon: const Icon(Icons.calendar_today, size: 15),
                  label: Text(
                    _selectedDateFilter.isEmpty ? (isSi ? 'සියලු දින' : 'All Dates') : _selectedDateFilter,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              if (_selectedDateFilter.isNotEmpty)
                IconButton(
                  tooltip: 'Clear Date',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () {
                    setState(() => _selectedDateFilter = '');
                    refreshReconciliation();
                  },
                ),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: collectors.any((c) => c.collectorId == _selectedCollectorFilter)
                      ? _selectedCollectorFilter
                      : '',
                  isExpanded: true,
                  decoration: const InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    border: OutlineInputBorder(),
                    filled: true,
                    fillColor: Colors.white,
                  ),
                  items: [
                    DropdownMenuItem<String>(
                      value: '',
                      child: Text(isSi ? 'සියලු Collectors' : 'All Collectors', overflow: TextOverflow.ellipsis),
                    ),
                    ...collectors.map(
                      (c) => DropdownMenuItem<String>(
                        value: c.collectorId,
                        child: Text(
                          c.fullName.isNotEmpty ? c.fullName : c.username,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: (val) {
                    setState(() => _selectedCollectorFilter = val ?? '');
                    refreshReconciliation();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Summary KPI Grid
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _kpiChip('Total', _summary.total, const Color(0xFF1E293B), 'ALL'),
              _kpiChip('Uploaded', _summary.scanned, AppTheme.successGreen, 'SCANNED_UPLOADED'),
              _kpiChip('No Signed Proof', _summary.deliveredNoProof, const Color(0xFFD97706), 'DELIVERED_NO_PROOF'),
              _kpiChip('Not Delivered', _summary.notDelivered, AppTheme.dangerRed, 'NOT_DELIVERED'),
              _kpiChip('Errors', _summary.errors, const Color(0xFFEA580C), 'SCAN_UPLOAD_ERROR'),
              _kpiChip('Awaiting', _summary.awaiting, AppTheme.primaryBlue, 'AWAITING_ACTION'),
              _kpiChip('Exceptions', _summary.exceptions, const Color(0xFF7C3AED), 'AUTHORISED_EXCEPTION'),
              _kpiChip(isSi ? 'ඉවත් කළ' : 'Removed', _summary.removed, const Color(0xFFBE123C), 'REMOVED_BY_ADMIN'),
              _manualPendingChip(),
            ],
          ),
          const SizedBox(height: 12),

          if (_isLoadingRecon)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_reconError != null)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.dangerRed.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(_reconError!, style: GoogleFonts.inter(color: AppTheme.dangerRed)),
            )
          else if (displayedItems.isEmpty)
            Container(
              padding: const EdgeInsets.all(28),
              alignment: Alignment.center,
              child: Text(
                isSi ? 'ගැලපෙන ඉන්වොයිසි හමු නොවීය.' : 'No delivery records found for the current filters.',
                style: GoogleFonts.inter(color: AppTheme.textMuted),
              ),
            )
          else
            ...displayedItems.map((item) => _buildAssignmentCard(item, isSi)),
        ],
      ),
        ),
      ),
    );
  }

  Widget _kpiChip(String label, int count, Color color, String statusKey) {
    final selected = !_onlyManualPending && _selectedStatusFilter == statusKey;
    return InkWell(
      onTap: () {
        setState(() {
          _onlyManualPending = false;
          _selectedStatusFilter = statusKey;
        });
        refreshReconciliation();
      },
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? color : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: selected ? color : color.withValues(alpha: 0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$count',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: selected ? Colors.white : color,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: selected ? Colors.white : AppTheme.textDark,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _manualPendingChip() {
    const color = Color(0xFFB45309);
    return InkWell(
      onTap: () => setState(() => _onlyManualPending = !_onlyManualPending),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: _onlyManualPending ? color : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _onlyManualPending ? color : color.withValues(alpha: 0.45)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${_summary.manualPending}',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: _onlyManualPending ? Colors.white : color,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              'Manual Auth Pending',
              style: GoogleFonts.inter(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: _onlyManualPending ? Colors.white : AppTheme.textDark,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAssignmentCard(DeliveryAssignment item, bool isSi) {
    final isAdmin = Provider.of<AppState>(context, listen: false).isAdmin;
    final statusColor = _statusColor(item.deliveryStatus);
    final hasFile = item.driveFileId != null && item.driveFileId!.isNotEmpty;
    final isDownloading = _downloadingId == '${item.id}';
    final removalReason = (item.exceptionReason != null && item.exceptionReason!.isNotEmpty)
        ? item.exceptionReason!
        : (item.statusNotes ?? '');

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: item.isPendingManualVerification
              ? const Color(0xFFF59E0B)
              : Colors.grey.shade200,
          width: item.isPendingManualVerification ? 1.4 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.invoiceNo,
                  style: GoogleFonts.inter(fontSize: 14.5, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _statusLabel(item.deliveryStatus),
                  style: GoogleFonts.inter(fontSize: 10.5, fontWeight: FontWeight.w700, color: statusColor),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${item.customerName}${item.customerCode.isNotEmpty ? ' (${item.customerCode})' : ''}',
            style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: AppTheme.textDark),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              _metaTag(Icons.person, item.collectorName.isNotEmpty ? item.collectorName : item.collectorId),
              _metaTag(Icons.calendar_today, item.deliveryDate),
              if (item.town.isNotEmpty) _metaTag(Icons.location_on, item.town),
              _metaTag(Icons.payments, 'Rs. ${NumberFormat('#,##0.00').format(item.invoiceAmount)}'),
            ],
          ),
          if (item.driverName.isNotEmpty || item.routeName.isNotEmpty || item.vehicleNumber.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              [
                if (item.routeName.isNotEmpty) 'Route: ${item.routeName}',
                if (item.driverName.isNotEmpty) 'Driver: ${item.driverName}',
                if (item.vehicleNumber.isNotEmpty) 'Vehicle: ${item.vehicleNumber}',
              ].join(' · '),
              style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted),
            ),
          ],
          if (item.verificationStatus != 'PENDING') ...[
            const SizedBox(height: 6),
            Text(
              'Verification: ${item.verificationStatus}'
              '${item.ocrDetectedInvoiceNo != null && item.ocrDetectedInvoiceNo!.isNotEmpty ? ' (OCR: ${item.ocrDetectedInvoiceNo})' : ''}'
              '${item.authorizedBy != null && item.authorizedBy!.isNotEmpty ? ' • By ${item.authorizedBy}' : ''}',
              style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: item.isPendingManualVerification ? const Color(0xFFB45309) : AppTheme.textMuted,
              ),
            ),
          ],
          if (item.isRemoved) ...[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF1F2),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFFECDD3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Removed by ${item.authorizedBy != null && item.authorizedBy!.isNotEmpty ? item.authorizedBy : 'Admin'}',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: const Color(0xFFBE123C),
                    ),
                  ),
                  if (removalReason.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      'Reason: $removalReason',
                      style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFF9F1239)),
                    ),
                  ],
                ],
              ),
            ),
          ] else ...[
            if (item.exceptionReason != null && item.exceptionReason!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                'Exception: ${item.exceptionReason}',
                style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFF7C3AED)),
              ),
            ],
            if (item.statusNotes != null && item.statusNotes!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                'Notes: ${item.statusNotes}',
                style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted),
              ),
            ],
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (hasFile) ...[
                ElevatedButton.icon(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => InAppDocumentViewerScreen(
                          fileId: item.driveFileId!,
                          fileName: item.driveFileName ?? '${item.invoiceNo}.pdf',
                          driveViewUrl: item.driveViewUrl,
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.picture_as_pdf, size: 16),
                  label: Text(isSi ? 'PDF බලන්න' : 'View PDF'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryBlue,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: isDownloading ? null : () => _downloadPdf(item),
                  icon: isDownloading
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.download, size: 16),
                  label: Text(isSi ? 'බාගන්න' : 'Download PDF'),
                ),
              ],
              if (item.isPendingManualVerification) ...[
                ElevatedButton.icon(
                  onPressed: () => _authorizeAssignment(
                    item,
                    'APPROVE_MANUAL',
                    title: 'Approve Manual Verification',
                    hint: 'Authorization note (optional)',
                  ),
                  icon: const Icon(Icons.verified, size: 16),
                  label: const Text('Approve Scan'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.successGreen,
                    foregroundColor: Colors.white,
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => _authorizeAssignment(
                    item,
                    'REJECT_RESCAN',
                    title: 'Reject & Request Rescan',
                    hint: 'Reason for rescan',
                  ),
                  icon: const Icon(Icons.refresh, size: 16, color: AppTheme.dangerRed),
                  label: const Text('Reject Rescan', style: TextStyle(color: AppTheme.dangerRed)),
                ),
              ],
              if (!item.isUploaded && !item.isRemoved && item.deliveryStatus != 'AUTHORISED_EXCEPTION')
                OutlinedButton.icon(
                  onPressed: () => _authorizeAssignment(
                    item,
                    'RECORD_EXCEPTION',
                    title: 'Record Authorised Exception',
                    hint: 'Exception reason *',
                    requireNotes: true,
                  ),
                  icon: const Icon(Icons.gavel, size: 16, color: Color(0xFF7C3AED)),
                  label: const Text('Record Exception', style: TextStyle(color: Color(0xFF7C3AED))),
                ),
              if (isAdmin && !item.isUploaded && !item.isRemoved)
                OutlinedButton.icon(
                  onPressed: () => _authorizeAssignment(
                    item,
                    'REMOVE_DOCUMENT',
                    title: isSi ? 'ලේඛනය ඉවත් කරන්න' : 'Remove Unscanned Document',
                    hint: isSi ? 'ඉවත් කිරීමට හේතුව *' : 'Reason for removal *',
                    requireNotes: true,
                    isDestructive: true,
                    quickReasons: const [
                      'Unable to scan document',
                      'Invoice cancelled',
                      'Rescheduled to next day',
                      'Shop closed / returned',
                      'Duplicate / wrong truck sheet',
                    ],
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFBE123C),
                    side: const BorderSide(color: Color(0xFFFDA4AF)),
                  ),
                  icon: const Icon(Icons.delete_outline_rounded, size: 16, color: Color(0xFFBE123C)),
                  label: Text(
                    isSi ? 'ඉවත් කරන්න (Remove)' : 'Remove Document',
                    style: const TextStyle(color: Color(0xFFBE123C)),
                  ),
                ),
              if (isAdmin && item.isRemoved)
                OutlinedButton.icon(
                  onPressed: () => _authorizeAssignment(
                    item,
                    'RESTORE_PENDING',
                    title: isSi ? 'නැවත Pending ලෙස සකසන්න' : 'Restore to Collector Pending',
                    hint: isSi ? 'සටහන (අත්‍යවශ්‍ය නැත)' : 'Restore note (optional)',
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.primaryBlue,
                    side: BorderSide(color: AppTheme.primaryBlue.withValues(alpha: 0.45)),
                  ),
                  icon: const Icon(Icons.restore_rounded, size: 16, color: AppTheme.primaryBlue),
                  label: Text(
                    isSi ? 'නැවත Pending කරන්න' : 'Restore to Pending',
                    style: const TextStyle(color: AppTheme.primaryBlue),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _metaTag(IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: AppTheme.textMuted),
        const SizedBox(width: 4),
        Text(text, style: GoogleFonts.inter(fontSize: 11.5, color: AppTheme.textMuted)),
      ],
    );
  }

  Widget _miniStat(String label, String value) {
    return Column(
      children: [
        Text(value, style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.bold, color: AppTheme.primaryBlue)),
        Text(label, style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted)),
      ],
    );
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'SCANNED_UPLOADED':
        return AppTheme.successGreen;
      case 'DELIVERED_NO_PROOF':
        return const Color(0xFFD97706);
      case 'NOT_DELIVERED':
        return AppTheme.dangerRed;
      case 'SCAN_UPLOAD_ERROR':
        return const Color(0xFFEA580C);
      case 'AUTHORISED_EXCEPTION':
        return const Color(0xFF7C3AED);
      case 'REMOVED_BY_ADMIN':
        return const Color(0xFFBE123C);
      default:
        return AppTheme.primaryBlue;
    }
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'SCANNED_UPLOADED':
        return 'Scanned & Uploaded';
      case 'DELIVERED_NO_PROOF':
        return 'Delivered (No Proof)';
      case 'NOT_DELIVERED':
        return 'Not Delivered';
      case 'SCAN_UPLOAD_ERROR':
        return 'Scan / Upload Error';
      case 'AUTHORISED_EXCEPTION':
        return 'Authorised Exception';
      case 'REMOVED_BY_ADMIN':
        return 'Removed by Admin';
      default:
        return 'Awaiting Action';
    }
  }
}
