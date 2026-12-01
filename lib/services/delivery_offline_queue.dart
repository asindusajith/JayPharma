import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class QueuedDeliveryScan {
  final int assignmentId;
  final String invoiceNo;
  final String customerName;
  final String collectorId;
  final String? ocrDetectedInvoiceNo;
  final String ocrFullText;
  final String verificationMode; // OCR_MATCHED or MANUAL_REQUEST
  final String pdfBase64;
  final DateTime queuedAt;

  const QueuedDeliveryScan({
    required this.assignmentId,
    required this.invoiceNo,
    required this.customerName,
    required this.collectorId,
    this.ocrDetectedInvoiceNo,
    required this.ocrFullText,
    required this.verificationMode,
    required this.pdfBase64,
    required this.queuedAt,
  });

  Map<String, dynamic> toJson() => {
        'assignmentId': assignmentId,
        'invoiceNo': invoiceNo,
        'customerName': customerName,
        'collectorId': collectorId,
        'ocrDetectedInvoiceNo': ocrDetectedInvoiceNo,
        'ocrFullText': ocrFullText,
        'verificationMode': verificationMode,
        'pdfBase64': pdfBase64,
        'queuedAt': queuedAt.toIso8601String(),
      };

  factory QueuedDeliveryScan.fromJson(Map<String, dynamic> json) => QueuedDeliveryScan(
        assignmentId: json['assignmentId'] is int ? json['assignmentId'] : int.tryParse(json['assignmentId']?.toString() ?? '0') ?? 0,
        invoiceNo: json['invoiceNo']?.toString() ?? '',
        customerName: json['customerName']?.toString() ?? '',
        collectorId: json['collectorId']?.toString() ?? '',
        ocrDetectedInvoiceNo: json['ocrDetectedInvoiceNo']?.toString(),
        ocrFullText: json['ocrFullText']?.toString() ?? '',
        verificationMode: json['verificationMode']?.toString() ?? 'OCR_MATCHED',
        pdfBase64: json['pdfBase64']?.toString() ?? '',
        queuedAt: DateTime.tryParse(json['queuedAt']?.toString() ?? '') ?? DateTime.now(),
      );
}

class DeliveryOfflineQueueService {
  static const String _storageKey = 'delivery_offline_scan_queue_v1';

  static Future<List<QueuedDeliveryScan>> getQueuedScans() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw == null || raw.isEmpty) return [];
      final List<dynamic> list = jsonDecode(raw);
      return list.map((e) => QueuedDeliveryScan.fromJson(e as Map<String, dynamic>)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> enqueueScan(QueuedDeliveryScan item) async {
    final existing = await getQueuedScans();
    // Prevent duplicate queue entry for same assignmentId/invoiceNo
    existing.removeWhere((e) => e.assignmentId == item.assignmentId);
    existing.add(item);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, jsonEncode(existing.map((e) => e.toJson()).toList()));
  }

  static Future<void> removeScan(int assignmentId) async {
    final existing = await getQueuedScans();
    existing.removeWhere((e) => e.assignmentId == assignmentId);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, jsonEncode(existing.map((e) => e.toJson()).toList()));
  }

  /// Attempts to flush all offline queued scans to backend/Drive. Returns count uploaded.
  static Future<int> flushQueue(String apiBaseUrl) async {
    final items = await getQueuedScans();
    if (items.isEmpty) return 0;

    int uploadedCount = 0;
    for (final item in items) {
      try {
        final res = await http
            .post(
              Uri.parse('$apiBaseUrl/delivery/assignments/${item.assignmentId}/upload-scan'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'fileBase64': item.pdfBase64,
                'ocrDetectedInvoiceNo': item.ocrDetectedInvoiceNo,
                'ocrFullText': item.ocrFullText,
                'verificationMode': item.verificationMode,
                'collectorId': item.collectorId,
              }),
            )
            .timeout(const Duration(seconds: 40));

        if (res.statusCode == 200 || res.statusCode == 409) {
          // 200 uploaded OR 409 duplicate already uploaded -> safe to remove from queue
          await removeScan(item.assignmentId);
          if (res.statusCode == 200) uploadedCount++;
        }
      } catch (_) {
        // Still offline or timeout — keep safely queued on device
        break;
      }
    }
    return uploadedCount;
  }
}
